import Foundation

/// How well a speech model hears a language, for the "Which languages do you
/// dictate in?" picker. Three tiers, one source of truth for Mac and iOS.
///
/// Measured on FLEURS test (50 real clips per language), December 2026 —
/// `testdata/fleurs/results-2026-12.md`, made by
/// `scratch/multilingual-asr-check`. Word error rate, Parakeet Ultra, no hint:
///
/// - **Best** (2.2–5.1%, level with English's 4.7): en, de, es, fr, it, pt,
///   ru, uk.
/// - **Supported** (6.8–10.5%): nl, pl, cs, sk, hr, ro, bg, fi.
/// - **Varies** (12.8–32.2%): hu, sv, da, sl, el. Greek is 32% because
///   Parakeet's vocabulary has no `ς`.
/// - **Not offered**: Norwegian (63.9%, it comes out Swedish) and Catalan
///   (70.3%; NaturalLanguage reads 44 of 50 outputs as another language).
///
/// iPhone and iPad suggest Parakeet v3, where Finnish (13.7) and Romanian
/// (15.4) fall to **varies**; every other language keeps its tier. The list
/// there is v3's whichever model is chosen, so it matches the App Store copy
/// and doesn't change under someone who switches to Ultra.
///
/// Whisper Large v3 Turbo (the multilingual Whisper) adds the languages
/// Parakeet can't hear: nb 10.4, ca 7.1, tr 6.5, id 8.5, ms 7.1, vi 9.9 WER and
/// ja 9.0, ko 6.9 CER as **supported**; ar 17.0, he 37.6, hi 48.4 WER and
/// zh 17.1, th 16.3 CER as **varies**. The Parakeet languages keep their
/// Parakeet tier there: on most Turbo is level or worse, and it's 10–15×
/// slower. Two measure better on Turbo — Greek (12.7 vs 32.2) and Swedish
/// (10.1 vs 13.9) — but stay where they are for now, so a tier doesn't change
/// under someone who switches engines. The English-only Whisper checkpoints
/// (`.en`) hear English alone.
///
/// The tiers are guidance, not a fence: a tier says what most people get, and
/// "Results vary" exists so a language that works for some accents isn't
/// hidden from the people it works for.
public enum LanguageSupportTier: Int, CaseIterable, Sendable, Comparable {
    case best
    case supported
    case varies

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// Section titles and subtitles, shared by the Mac and iOS pickers.
    public var title: String {
        switch self {
        case .best:      return "Best results"
        case .supported: return "Supported"
        case .varies:    return "Results vary"
        }
    }

    public var subtitle: String {
        switch self {
        case .best:      return "As accurate as English"
        case .supported: return "Works well for most people"
        case .varies:    return "Depends on your accent and how you speak. Try it and see."
        }
    }

    /// Title for the group of selected languages the current model doesn't
    /// offer (`PickerSection.tier == nil`).
    public static let unsupportedTitle = "Not supported by your speech model"
}

/// The kind of speech model a language is being offered for. DictatorCore
/// can't see the Mac's engine settings, so each app maps its own onto this.
public enum SpeechModelFamily: Sendable, Equatable {
    /// Parakeet on the Mac, tiered on Ultra, the default there. Cohere, parked
    /// and Debug-only, is treated as Parakeet too.
    case parakeet
    /// Parakeet on iPhone and iPad, tiered on v3, the multilingual model
    /// suggested there.
    case parakeetMobile
    /// Multilingual Whisper (Large v3 Turbo).
    case whisperMultilingual
    /// The English-only Whisper checkpoints.
    case englishOnly
}

extension DictationLanguage {
    /// The tier for this language on a model family, or nil when it isn't
    /// offered there at all.
    public func supportTier(on family: SpeechModelFamily) -> LanguageSupportTier? {
        if self == .auto { return nil }
        switch family {
        case .englishOnly:
            return self == .english ? .best : nil
        case .parakeet:
            return parakeetTier
        case .parakeetMobile:
            switch self {
            case .finnish, .romanian: return .varies
            default: return parakeetTier
            }
        case .whisperMultilingual:
            if let tier = parakeetTier { return tier }
            switch self {
            case .norwegian, .catalan, .turkish, .indonesian, .malay, .vietnamese, .japanese, .korean:
                return .supported
            case .arabic, .chinese, .thai, .greek, .hebrew, .hindi:
                return .varies
            default:
                return nil
            }
        }
    }

    private var parakeetTier: LanguageSupportTier? {
        switch self {
        case .english, .german, .spanish, .french, .italian, .portuguese, .russian, .ukrainian:
            return .best
        case .dutch, .polish, .czech, .slovak, .croatian, .romanian, .bulgarian, .finnish:
            return .supported
        case .swedish, .danish, .hungarian, .slovenian, .greek:
            return .varies
        default:
            return nil
        }
    }

    /// The language's name in itself — "Deutsch", "Ελληνικά", "norsk" →
    /// "Norsk" — capitalised by its own rules.
    public var nativeName: String {
        guard self != .auto else { return label }
        let own = Locale(identifier: rawValue)
        return own.localizedString(forLanguageCode: rawValue)?.capitalized(with: own) ?? label
    }

    /// The language's name in the UI's language ("German" on an English Mac).
    public var localizedName: String {
        guard self != .auto else { return label }
        return Locale.current.localizedString(forLanguageCode: rawValue)?.capitalized(with: Locale.current) ?? label
    }

    // MARK: - Flags

    /// An emoji flag for the language. Languages spoken across several
    /// countries take the device's region when it's one of theirs, so an
    /// American sees 🇺🇸 for English and a Brazilian 🇧🇷 for Portuguese.
    /// `region` is an ISO 3166 code ("US"); nil uses each language's default.
    public func flag(region: String?) -> String {
        Self.flagEmoji(countryCode: flagCountry(region: region?.uppercased()))
    }

    /// The flag for the device's current region.
    public var deviceFlag: String { flag(region: Locale.current.region?.identifier) }

    func flagCountry(region: String?) -> String {
        func pick(_ options: Set<String>, default fallback: String) -> String {
            if let region, options.contains(region) { return region }
            return fallback
        }
        switch self {
        case .auto:       return ""
        case .english:    return pick(["US", "CA", "AU", "IE", "NZ"], default: "GB")
        case .spanish:
            // Not the US: Spanish there isn't one country's, and 🇺🇸 already
            // stands for English.
            return pick(["MX", "AR", "CO", "CL", "PE", "VE", "EC", "GT", "CU", "BO", "DO",
                         "HN", "PY", "SV", "NI", "CR", "PA", "UY", "PR"], default: "ES")
        case .portuguese: return pick(["BR"], default: "PT")
        case .french:     return pick(["CA", "BE", "CH"], default: "FR")
        case .german:     return pick(["AT", "CH"], default: "DE")
        case .dutch:      return pick(["BE"], default: "NL")
        case .chinese:    return pick(["TW", "HK"], default: "CN")
        case .arabic:
            return pick(["AE", "BH", "DZ", "EG", "IQ", "JO", "KW", "LB", "LY", "MA", "MR",
                         "OM", "PS", "QA", "SA", "SD", "SO", "SY", "TN", "YE", "DJ", "KM"],
                        default: "EG")
        case .malay:      return "MY"
        case .italian:    return "IT"
        // Andorra is the one country with Catalan as its sole official
        // language, and there is no emoji for Catalonia.
        case .catalan:    return "AD"
        case .swedish:    return "SE"
        case .danish:     return "DK"
        case .norwegian:  return "NO"
        case .finnish:    return "FI"
        case .polish:     return "PL"
        case .czech:      return "CZ"
        case .slovak:     return "SK"
        case .slovenian:  return "SI"
        case .croatian:   return "HR"
        case .romanian:   return "RO"
        case .hungarian:  return "HU"
        case .bulgarian:  return "BG"
        case .greek:      return "GR"
        case .russian:    return "RU"
        case .ukrainian:  return "UA"
        case .turkish:    return "TR"
        case .hebrew:     return "IL"
        case .hindi:      return "IN"
        case .japanese:   return "JP"
        case .korean:     return "KR"
        case .vietnamese: return "VN"
        case .thai:       return "TH"
        case .indonesian: return "ID"
        }
    }

    /// "GB" → 🇬🇧, via the regional indicator symbols.
    static func flagEmoji(countryCode: String) -> String {
        var out = ""
        for scalar in countryCode.uppercased().unicodeScalars {
            guard ("A"..."Z").contains(scalar),
                  let indicator = Unicode.Scalar(0x1F1E6 + scalar.value - 0x41) else { return "" }
            out.unicodeScalars.append(indicator)
        }
        return out
    }

    // MARK: - Picker

    /// One group of tiles in the picker.
    public struct PickerSection: Identifiable, Sendable {
        /// nil for the trailing group of selected languages the current model
        /// doesn't offer.
        public let tier: LanguageSupportTier?
        public let languages: [DictationLanguage]
        public var id: Int { tier?.rawValue ?? -1 }
    }

    /// The picker's groups for a model family: Best, Supported, Results vary,
    /// each sorted by English name with English first, then — only when some
    /// exist — the selected languages this model doesn't offer. Those are
    /// kept rather than dropped, so switching models (or an update narrowing
    /// a list) never silently changes what someone told us they speak.
    public static func pickerSections(for family: SpeechModelFamily,
                                      selected: [DictationLanguage]) -> [PickerSection] {
        var sections: [PickerSection] = LanguageSupportTier.allCases.compactMap { tier in
            let languages = selectable
                .filter { $0.supportTier(on: family) == tier }
                .sorted { a, b in
                    if a == .english { return b != .english }
                    if b == .english { return false }
                    return a.label < b.label
                }
            return languages.isEmpty ? nil : PickerSection(tier: tier, languages: languages)
        }
        let unsupported = selected.filter { $0 != .auto && $0.supportTier(on: family) == nil }
        if !unsupported.isEmpty {
            sections.append(PickerSection(tier: nil, languages: unsupported.sorted { $0.label < $1.label }))
        }
        return sections
    }

    /// The language a multi-language user mostly dictates in: the stored
    /// choice while it's still one of theirs, else the first of them. Nil
    /// with fewer than two, where there's nothing to choose between.
    public static func effectivePrimary(_ stored: DictationLanguage?,
                                        among languages: [DictationLanguage]) -> DictationLanguage? {
        guard languages.count >= 2 else { return nil }
        if let stored, languages.contains(stored) { return stored }
        return languages.first
    }
}
