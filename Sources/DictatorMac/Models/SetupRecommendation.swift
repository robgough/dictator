import Foundation

/// The speech and formatting models we'd pick for someone's languages on
/// their Mac, and why. A pure function of its inputs, so the onboarding
/// Models step and Settings' "Recommended for this Mac" card can't disagree,
/// and `scratch/setup-recommendation-check` can run it over every case.
///
/// Where the rules come from (December 2026):
/// - **Speech.** Parakeet Ultra is level with or better than Whisper Turbo in
///   most languages it hears, 10–15× faster, and the only one of the two with
///   a live preview (`testdata/fleurs/results-2026-12.md`). It can't hear Norwegian (64% WER, comes out Swedish), Catalan (70%) or the
///   Whisper-only languages, and Greek is 32% on it (no `ς` in its
///   vocabulary) against 12.7% on Whisper Large v3 Turbo; those go to
///   Turbo. Swedish is also better on Turbo (10.1 vs 13.9) but not by enough
///   to pay 10–15× the time and no live preview.
/// - **Formatting.** English keeps today's pick exactly (Apple's model when
///   it's usable, else the memory tier's MLX model). Any other language
///   needs a model that keeps it: Apple's model translated 9–13 of 46 short
///   German, French, Spanish, Italian and Portuguese dictations into English,
///   and Qwen 3.5 2B did the same on the ambiguous-cue set
///   (`scratch/language-check`, `scratch/ambiguous-cue-check`). Those outputs
///   are now thrown out by `LanguageCheck`, so the cost is lost formatting,
///   not wrong text — which is why the leanest Macs still get Apple's model
///   rather than none.
struct SetupRecommendation: Equatable, Sendable {
    enum Speech: Equatable, Sendable {
        case parakeet(id: String)
        case whisper(id: String)
    }

    enum Formatting: Equatable, Sendable {
        case apple
        case mlx(id: String)
        case none
    }

    struct Inputs: Sendable {
        var languages: [DictationLanguage]
        var primary: DictationLanguage?
        var memoryTier: SystemMemory.Tier
        /// "16 GB", for the one reason that mentions it.
        var memoryLabel: String
        var appleUsable: Bool
        /// The MLX pick for this memory tier with no language in mind —
        /// `ModelCatalog.recommendedLLMID`, passed in so this stays pure.
        var tierMLXPick: String
    }

    let speech: Speech
    /// Why, in a short sentence. No numbers that weren't measured.
    let speechReason: String
    let formatting: Formatting
    let formattingReason: String

    /// Identifies the recommendation (not its wording), for "Keep mine".
    var signature: String {
        let sp: String = switch speech {
        case .parakeet(let id): "parakeet:\(id)"
        case .whisper(let id): "whisper:\(id)"
        }
        let f: String = switch formatting {
        case .apple: "apple"
        case .none: "none"
        case .mlx(let id): "mlx:\(id)"
        }
        return sp + "|" + f
    }

    /// The languages Parakeet does worse on than Turbo by enough to switch.
    static let whisperBetterOnParakeetLanguages: Set<DictationLanguage> = [.greek]

    static func make(_ inputs: Inputs) -> SetupRecommendation {
        let languages = inputs.languages.filter { $0 != .auto }
        let nonEnglish = languages.filter { $0 != .english }

        // MARK: Speech
        let unheard = languages.filter { $0.supportTier(on: .parakeet) == nil }
        let betterOnWhisper = languages.filter { whisperBetterOnParakeetLanguages.contains($0) }
        let speech: Speech
        let speechReason: String
        if !unheard.isEmpty {
            speech = .whisper(id: ModelCatalog.whisperTurboID)
            let varies = unheard.filter { $0.supportTier(on: .whisperMultilingual) == .varies }
            speechReason = "Parakeet can’t hear \(Self.shortList(unheard))."
                + (varies.isEmpty ? "" : varies == unheard ? " Results vary." : " Results vary in \(Self.shortList(varies)).")
        } else if !betterOnWhisper.isEmpty {
            speech = .whisper(id: ModelCatalog.whisperTurboID)
            speechReason = "Makes fewer than half Parakeet’s mistakes in \(Self.shortList(betterOnWhisper))."
        } else {
            speech = .parakeet(id: ModelCatalog.defaultParakeet.id)
            // Not "most accurate": Whisper beats it in Swedish and Danish, and
            // is level in English. Speed and the tier are what's true of all.
            let varies = languages.filter { $0.supportTier(on: .parakeet) == .varies }
            if !varies.isEmpty {
                speechReason = "Fast, with a live preview. Results vary in \(Self.shortList(varies))."
            } else if languages.isEmpty {
                speechReason = "Fast and accurate, with a live preview."
            } else {
                speechReason = "Fast and accurate in \(languages.count > 3 ? "all your languages" : Self.shortList(languages)), with a live preview."
            }
        }

        // MARK: Formatting
        let speechRAM: Int = {
            switch speech {
            case .parakeet(let id): return ModelCatalog.parakeet(id: id)?.approxRAMMB ?? 750
            case .whisper(let id): return ModelCatalog.whisper(id: id)?.approxRAMMB ?? 2000
            }
        }()

        let formatting: Formatting
        let formattingReason: String
        if nonEnglish.isEmpty {
            // English, or nothing chosen: exactly what new installs got before.
            if inputs.appleUsable {
                formatting = .apple
                formattingReason = "Built into macOS: nothing to download, no extra memory."
            } else if inputs.tierMLXPick == ModelCatalog.noneLLMID {
                formatting = .none
                formattingReason = "\(inputs.memoryLabel) is tight for a formatting model alongside speech."
            } else {
                formatting = .mlx(id: inputs.tierMLXPick)
                formattingReason = "The best fit for \(inputs.memoryLabel) of memory."
            }
        } else {
            let keeper = Self.languageKeepingPick(tierPick: inputs.tierMLXPick)
            let fits = keeper.flatMap { id in ModelCatalog.llm(id: id) }
                .map { SystemMemory.fit(transcriptionRAM: speechRAM, llmRAM: $0.approxRAMMB, tier: inputs.memoryTier) != .tooLarge } ?? false
            if let keeper, inputs.memoryTier != .lean, fits {
                formatting = .mlx(id: keeper)
                let measured = nonEnglish.filter { Self.appleTranslationMeasured.contains($0) }
                if inputs.appleUsable, let first = measured.first {
                    formattingReason = "Keeps \(first.localizedName) in \(first.localizedName). Apple’s built-in model switched about 1 in 4 short non-English dictations to English."
                } else if let untested = nonEnglish.first(where: { $0.supportTier(on: .parakeet) == nil }) {
                    // The formatting checks ran on Parakeet's languages only.
                    formattingReason = "Smaller models lean towards English. Not yet tested in \(untested.localizedName)."
                } else {
                    let first = inputs.primary.flatMap { nonEnglish.contains($0) ? $0 : nil } ?? nonEnglish[0]
                    formattingReason = "Keeps \(first.localizedName) in \(first.localizedName)."
                }
            } else if inputs.appleUsable {
                formatting = .apple
                formattingReason = "Fits in \(inputs.memoryLabel). If it turns a dictation into English, you get the plain transcript."
            } else {
                formatting = .none
                formattingReason = "\(inputs.memoryLabel) is tight for a formatting model alongside speech."
            }
        }

        return SetupRecommendation(speech: speech, speechReason: speechReason,
                                   formatting: formatting, formattingReason: formattingReason)
    }

    // MARK: - What's wrong with a current setup

    /// Why someone's current speech model is a problem for their languages,
    /// worded against that model, or nil when it isn't. Settings shows a row
    /// only for these: a setup that merely differs from our pick (Parakeet v3
    /// rather than Ultra, Whisper Turbo for German) isn't wrong, and nagging
    /// about it is policing, not guidance.
    static func speechIssue(current: Speech, languages: [DictationLanguage]) -> String? {
        let languages = languages.filter { $0 != .auto }
        let nonEnglish = languages.filter { $0 != .english }
        switch current {
        case .parakeet(let id):
            if !nonEnglish.isEmpty, (ModelCatalog.parakeet(id: id)?.languageCount ?? 25) <= 1 {
                return "\(ModelCatalog.parakeet(id: id)?.displayName ?? "This model") hears English only."
            }
            let unheard = languages.filter { $0.supportTier(on: .parakeet) == nil }
            if !unheard.isEmpty { return "Parakeet can’t hear \(list(unheard.map(\.localizedName)))." }
            let worse = languages.filter { whisperBetterOnParakeetLanguages.contains($0) }
            if !worse.isEmpty {
                return "Parakeet makes more than twice Whisper Turbo’s mistakes in \(list(worse.map(\.localizedName)))."
            }
            return nil
        case .whisper(let id):
            if !nonEnglish.isEmpty, (ModelCatalog.whisper(id: id)?.languageCount ?? 1) <= 1 {
                return "\(ModelCatalog.whisper(id: id)?.displayName ?? "This model") hears English only."
            }
            return nil
        }
    }

    /// The same for formatting. Only measured failures: Apple's model or one
    /// without `keepsLanguage` for a non-English language, or a model too big
    /// for this Mac alongside its speech model. No formatting is always a
    /// deliberate choice, never an issue.
    static func formattingIssue(current: Formatting, speech: Speech,
                                languages: [DictationLanguage], memoryTier: SystemMemory.Tier,
                                memoryLabel: String) -> String? {
        let nonEnglish = languages.filter { $0 != .auto && $0 != .english }
        switch current {
        case .none:
            return nil
        case .apple:
            guard !nonEnglish.isEmpty else { return nil }
            if nonEnglish.contains(where: { appleTranslationMeasured.contains($0) }) {
                // Pooled over those five languages, so no single one is named.
                return "Apple’s built-in model switched about 1 in 4 short non-English dictations to English in our tests."
            }
            return "Apple’s built-in model switched some short dictations to English in our tests."
        case .mlx(let id):
            guard let model = ModelCatalog.llm(id: id) else { return nil }
            let speechRAM: Int = switch speech {
            case .parakeet(let sid): ModelCatalog.parakeet(id: sid)?.approxRAMMB ?? 750
            case .whisper(let wid): ModelCatalog.whisper(id: wid)?.approxRAMMB ?? 2000
            }
            if SystemMemory.fit(transcriptionRAM: speechRAM, llmRAM: model.approxRAMMB, tier: memoryTier) == .tooLarge {
                return "\(model.displayName) is too big for \(memoryLabel) alongside speech."
            }
            guard !nonEnglish.isEmpty, !model.keepsLanguage else { return nil }
            if id == "mlx-community/Qwen3.5-2B-4bit" {
                return "\(model.displayName) switched some non-English dictations to English in our tests."
            }
            return "\(model.displayName) hasn’t been tested outside English."
        }
    }

    /// The languages Apple's translation rate was measured on.
    static let appleTranslationMeasured: Set<DictationLanguage> = [.german, .french, .spanish, .italian, .portuguese]

    /// The tier's pick when it keeps languages, else the smallest catalog
    /// model that does (Qwen 3.5 4B). Nil only if the catalog has none.
    static func languageKeepingPick(tierPick: String) -> String? {
        if let m = ModelCatalog.llm(id: tierPick), m.keepsLanguage { return m.id }
        if ModelCatalog.defaultLLM.keepsLanguage { return ModelCatalog.defaultLLM.id }
        return ModelCatalog.llmModels.filter { $0.keepsLanguage && !$0.isLegacy }
            .min { $0.approxRAMMB < $1.approxRAMMB }?.id
    }

    /// "German", "German and English", "German, French and English".
    static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " and " + names.last!
        }
    }

    /// `list`, or "4 of your languages" once naming them would run on.
    static func shortList(_ languages: [DictationLanguage]) -> String {
        languages.count > 3 ? "\(languages.count) of your languages" : list(languages.map(\.localizedName))
    }

    // MARK: - Spoken punctuation examples

    /// A few cue phrases per language, for the onboarding card. Only
    /// languages whose tables were tested with native-speaker recordings;
    /// each phrase is asserted to convert in `scratch/setup-recommendation-check`.
    static let punctuationExamples: [DictationLanguage: [String]] = [
        .english:    ["comma", "question mark", "new line"],
        .german:     ["Komma", "Klammer auf", "neue Zeile"],
        .french:     ["virgule", "ouvrez la parenthèse", "à la ligne"],
        .spanish:    ["dos puntos", "abre paréntesis", "nueva línea"],
        .italian:    ["virgola", "apri parentesi", "a capo"],
        .portuguese: ["ponto de interrogação", "abre parênteses", "nova linha"],
    ]

    /// Examples for up to two of the user's languages, primary first.
    static func punctuationExamples(for languages: [DictationLanguage],
                                    primary: DictationLanguage?) -> [String] {
        var ordered = languages.filter { $0 != .auto }
        if let primary, let i = ordered.firstIndex(of: primary) {
            ordered.remove(at: i)
            ordered.insert(primary, at: 0)
        }
        if ordered.isEmpty { ordered = [.english] }
        let picks = ordered.compactMap { punctuationExamples[$0] }.prefix(2)
        switch picks.count {
        case 0: return []
        case 1: return picks[0]
        default: return Array(picks[0].prefix(2)) + Array(picks[1].prefix(1))
        }
    }
}

extension SystemMemory {
    /// `fit(transcriptionRAM:llmRAM:)` against a tier's size rather than this
    /// Mac's, so the recommender stays a pure function of its inputs.
    nonisolated static func fit(transcriptionRAM: Int, llmRAM: Int, tier: Tier) -> Fit {
        let totalMB: Double = switch tier {
        case .lean: 8 * 1024
        case .balanced: 16 * 1024
        case .generous: 24 * 1024
        case .ample: 32 * 1024
        }
        let fraction = Double(transcriptionRAM + llmRAM) / totalMB
        if fraction < 0.25 { return .comfortable }
        if fraction < 0.45 { return .tight }
        return .tooLarge
    }
}

extension ModelCatalog {
    static let whisperTurboID = "openai_whisper-large-v3-v20240930_turbo"

    /// The recommendation for this Mac right now.
    @MainActor
    static func setupRecommendation(languages: [DictationLanguage],
                                    primary: DictationLanguage?) -> SetupRecommendation {
        SetupRecommendation.make(.init(
            languages: languages,
            primary: primary,
            memoryTier: SystemMemory.tier,
            memoryLabel: SystemMemory.totalGBLabel,
            appleUsable: AppleFoundationAvailability.isUsable,
            tierMLXPick: recommendedLLMID
        ))
    }
}
