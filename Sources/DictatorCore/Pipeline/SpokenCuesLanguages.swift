import Foundation
import NaturalLanguage

/// Spoken punctuation in languages other than English: "Klammer auf" for "(",
/// "virgule" for ",", "punto y aparte" for a full stop and a new paragraph.
///
/// The English cues in `SpokenCues.swift` always run, as they always have, so
/// nobody who learned them loses them. A language's own table runs in front of
/// them when the dictation is in that language: the mode's spoken language if
/// it names one, otherwise whatever `NLLanguageRecognizer` makes of the
/// transcript (iOS has no spoken-language setting, and most Mac modes leave it
/// on Automatic).
///
/// Measured in scratch/spoken-cues-check against synthesised speech run
/// through Parakeet Ultra and v3: both write these cues out as words, usually
/// with a guessed comma, colon or full stop beside them ("komma,",
/// "Fragezeichen:", "gelesen? Fragezeichen"), so each cue also absorbs the
/// stray punctuation next to it. Numbers arrive as digits ("3,5%").
///
/// The words that double as ordinary nouns ("Punkt", "point", "punto",
/// "ponto", "coma") are protected after a determiner — "ein wichtiger Punkt",
/// "un point", "en punto" — the same one-directional guard as the English
/// "a question mark": it can only ever keep what was said. German gets one
/// extra word of window for a lowercase adjective, which works because German
/// nouns are capitalised and adjectives aren't, so "das Buch Punkt" is still
/// a full stop.
///
/// The guards still miss a noun after two adjectives or none ("un buen
/// punto", "a che punto siamo", "ein wirklich wichtiger Punkt"): on invented
/// dictations through Parakeet Ultra they ate 33 of 65 (scratch/ambiguous-cue-
/// check, `big5`). Spanish "punto" and "coma" (also "que coma", the verb) and
/// Italian "punto" are therefore `ambiguous`, left to the formatter when one
/// that can judge them runs; the guards still decide when none does. German,
/// French and Portuguese aren't: there the smaller flagged models (Qwen 3.5 4B,
/// Gemma 4 E2B) left 7–11 of 15 dictated stops as words, against the
/// patterns' 2, which costs more than the six or seven nouns it saves.
///
/// The other seventeen of Parakeet's European languages live in
/// `SpokenCuesMoreLanguages.swift`, with their own sources and guard.
extension SpokenCues {
    /// Languages with a cue table. Anything else gets the English cues only.
    static let localisedCueLanguages: [DictationLanguage] = [
        .german, .french, .spanish, .italian, .portuguese,
        .dutch, .swedish, .danish, .norwegian, .finnish, .polish, .czech, .slovak, .slovenian,
        .croatian, .romanian, .hungarian, .bulgarian, .greek, .russian, .ukrainian, .catalan,
    ]

    /// The cue language for a dictation: the mode's spoken language when it
    /// names one, else one of the user's languages (`among`; empty means any
    /// language with a table). One language needs no guessing; several go to
    /// `NLLanguageRecognizer`, constrained to those plus English, whose own
    /// cues always run. Returns nil — English cues only — when the answer is
    /// English, has no table, or the recogniser is unsure.
    ///
    /// The constraint is what keeps detection honest: close pairs (Czech and
    /// Slovak, Danish and Norwegian, Russian and Ukrainian) are easy to confuse
    /// on a short dictation, and the wrong table turns ordinary words into
    /// punctuation.
    ///
    /// `primary` is the language the user said they mostly dictate in. When
    /// the recogniser is unsure — a short dictation, mostly names — that's
    /// the better bet than English, so it's used if it's one of `languages`
    /// and has a table. A confident answer, English included, still wins.
    static func cueLanguage(
        for text: String,
        spoken: DictationLanguage,
        among languages: [DictationLanguage] = [],
        primary: DictationLanguage? = nil
    ) -> DictationLanguage? {
        if spoken != .auto {
            return localisedCueLanguages.contains(spoken) ? spoken : nil
        }
        if languages.count == 1 {
            return localisedCueLanguages.contains(languages[0]) ? languages[0] : nil
        }
        let candidates = languages.isEmpty ? localisedCueLanguages : languages
        guard candidates.contains(where: localisedCueLanguages.contains) else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = ([.english] + candidates).compactMap(\.nlLanguage)
        recognizer.processString(text)
        let fallback = primary.flatMap { p in
            languages.contains(p) && localisedCueLanguages.contains(p) ? p : nil
        }
        guard let (language, confidence) = recognizer.languageHypotheses(withMaximum: 1).first,
              confidence >= 0.6
        else { return fallback }
        guard let match = DictationLanguage(nlLanguage: language),
              localisedCueLanguages.contains(match),
              candidates.contains(match)
        else { return nil }
        return match
    }

    /// Tables to run after `language`'s own, for a language NaturalLanguage
    /// can't tell apart from it. It has no Slovenian at all and calls
    /// Slovenian text Croatian, so a "Croatian" dictation also gets the
    /// Slovenian cues, unless the user's languages leave Slovenian out. The
    /// two cue vocabularies barely overlap ("vejica", "pika", "oklepaj" aren't
    /// Croatian cues), so running both costs a Croatian speaker nothing.
    static func companionCueLanguages(of language: DictationLanguage,
                                      among languages: [DictationLanguage]) -> [DictationLanguage] {
        guard language == .croatian, languages.isEmpty || languages.contains(.slovenian) else { return [] }
        return [.slovenian]
    }

    // MARK: - Tables

    /// How a cue sits against its neighbours, which decides the stray
    /// punctuation and spaces it absorbs.
    enum CueRole {
        /// Attaches to the word before: , . ? ! : ; …
        case mark
        /// A full stop, question or exclamation mark — also replaces a
        /// terminator the recogniser already guessed ("gelesen? Fragezeichen").
        case terminal
        /// ( [ { „ « — no space after.
        case opener
        /// ) ] } “ » — no space before.
        case closer
        /// - / — no space either side ("E Bindestrich Mail" → "E-Mail").
        case joiner
        /// A spaced dash.
        case spaced
        /// Line and paragraph breaks.
        case lineBreak
    }

    struct LocalisedCue {
        /// Regex source, matched case-insensitively between word boundaries.
        let pattern: String
        let output: String
        let role: CueRole
        /// Non-empty for a cue word that is also an everyday word ("punt" is
        /// a full stop and a point), spelled as spoken. Only a reader of the
        /// sentence can tell which was meant, so when an LLM pass will run,
        /// these are left for it (`Options.deferAmbiguous`) and the list goes
        /// into its prompt (`ambiguousCueWords`).
        var ambiguous: [String] = []
    }

    struct CueTable {
        /// Longest phrases first: "punto y coma" must go before "punto".
        let cues: [LocalisedCue]
        /// Phrases lifted out of the text before any cue runs and put back
        /// afterwards, exactly as spoken.
        let protected: [String]
    }

    static func table(for language: DictationLanguage) -> CueTable? {
        switch language {
        case .german: return germanTable
        case .french: return frenchTable
        case .spanish: return spanishTable
        case .italian: return italianTable
        case .portuguese: return portugueseTable
        case .dutch: return dutchTable
        case .swedish: return swedishTable
        case .danish: return danishTable
        case .norwegian: return norwegianTable
        case .finnish: return finnishTable
        case .polish: return polishTable
        case .czech: return czechTable
        case .slovak: return slovakTable
        case .slovenian: return slovenianTable
        case .croatian: return croatianTable
        case .romanian: return romanianTable
        case .hungarian: return hungarianTable
        case .bulgarian: return bulgarianTable
        case .greek: return greekTable
        case .russian: return russianTable
        case .ukrainian: return ukrainianTable
        case .catalan: return catalanTable
        default: return nil
        }
    }

    private static let germanDeterminers =
        "der|die|das|den|dem|des|ein|eine|einen|einem|eines|einer|kein|keine|keinen|keinem|keines"
        + "|jeder|jeden|jedem|jedes|dieser|diesen|diesem|dieses|mein|meinen|meinem|dein|deinen|deinem"
        + "|sein|seinen|seinem|ihr|ihren|ihrem|unser|unseren|unserem|euren|welcher|welchen|welchem"
        + "|zum|beim|am|im|vom|um"

    private static let germanTable = CueTable(
        cues: [
            .init(pattern: "neuer[ \\t]+(?:absatz|abschnitt)", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:neue[ \\t]+zeile|zeilenumbruch)", output: "\n", role: .lineBreak),
            .init(pattern: "eckige[ \\t]+klammer[ \\t]+auf", output: "[", role: .opener),
            .init(pattern: "eckige[ \\t]+klammer[ \\t]+zu", output: "]", role: .closer),
            .init(pattern: "geschweifte[ \\t]+klammer[ \\t]+auf", output: "{", role: .opener),
            .init(pattern: "geschweifte[ \\t]+klammer[ \\t]+zu", output: "}", role: .closer),
            .init(pattern: "(?:runde[ \\t]+)?klammer[ \\t]+auf", output: "(", role: .opener),
            .init(pattern: "(?:runde[ \\t]+)?klammer[ \\t]+zu", output: ")", role: .closer),
            .init(pattern: "anführungszeichen[ \\t]+(?:unten|auf|an)", output: "\u{201E}", role: .opener),   // „
            .init(pattern: "anführungszeichen[ \\t]+(?:oben|zu|ab)", output: "\u{201C}", role: .closer),     // “
            .init(pattern: "auslassungspunkte", output: "\u{2026}", role: .mark),
            .init(pattern: "fragezeichen", output: "?", role: .terminal),
            .init(pattern: "ausrufezeichen", output: "!", role: .terminal),
            .init(pattern: "doppelpunkt", output: ":", role: .mark),
            .init(pattern: "(?:semikolon|strichpunkt)", output: ";", role: .mark),
            .init(pattern: "komma", output: ",", role: .mark),
            .init(pattern: "gedankenstrich", output: "\u{2013}", role: .spaced),   // German uses a spaced en dash
            .init(pattern: "bindestrich", output: "-", role: .joiner),
            .init(pattern: "schrägstrich", output: "/", role: .joiner),
            .init(pattern: "punkt", output: ".", role: .terminal),
        ],
        protected: [
            // Parakeet sometimes glues a noun "Punkt" to the cue after it
            // ("ein wichtiger Punktpunkt"). Lifting the first half leaves the
            // second free to become the full stop.
            "(?i:punkt)(?=(?i:punkt)\\b)",
            "(?i:punkt)[ \\t]+(?i:für)[ \\t]+(?i:punkt)",          // Punkt für Punkt
            // "ein wichtiger Punkt", "der Punkt", "auf den Punkt": a determiner,
            // then at most one lowercase word (an adjective — nouns are capitalised).
            "\\b(?i:\(germanDeterminers))[ \\t]+(?:[a-zäöüß]+[ \\t]+)?(?i:punkt)\\b",
            "(?i:punkt)(?=[ \\t]+\\d)",                            // um Punkt 12 Uhr
            "\\b(?i:null|eins|zwei|drei|vier|fünf|sechs|sieben|acht|neun|zehn)[ \\t]+(?i:komma)[ \\t]+\\w+",  // drei Komma fünf
            "\\d[ \\t]+(?i:komma)[ \\t]+\\d",                     // a decimal the recogniser left spaced
        ]
    )

    private static let frenchDeterminers =
        "le|la|les|l['’]|un|une|ce|cet|cette|ces|au|aux|du|des|mon|ton|son|notre|votre|leur|quel|chaque|aucun|à"

    private static let frenchTable = CueTable(
        cues: [
            .init(pattern: "nouveau[ \\t]+paragraphe", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:à[ \\t]+la[ \\t]+ligne|nouvelle[ \\t]+ligne|retour[ \\t]+à[ \\t]+la[ \\t]+ligne)", output: "\n", role: .lineBreak),
            .init(pattern: "(?:ouvrez|ouvrir|ouvre|ouvré)[ \\t]+(?:la[ \\t]+)?parenthèse|parenthèse[ \\t]+ouvrante", output: "(", role: .opener),
            .init(pattern: "(?:fermez|fermer|ferme|fermé)[ \\t]+(?:la[ \\t]+)?parenthèse|parenthèse[ \\t]+fermante", output: ")", role: .closer),
            .init(pattern: "(?:ouvrez|ouvrir|ouvre|ouvré)[ \\t]+(?:les[ \\t]+)?guillemets|guillemet[ \\t]+ouvrant", output: "\u{00AB}", role: .opener),   // «
            .init(pattern: "(?:fermez|fermer|ferme|fermé)[ \\t]+(?:les[ \\t]+)?guillemets|guillemet[ \\t]+fermant", output: "\u{00BB}", role: .closer),  // »
            .init(pattern: "points?[ \\t]+de[ \\t]+suspension", output: "\u{2026}", role: .mark),
            .init(pattern: "point[ \\t]+d['’][ \\t]*interrogation", output: "?", role: .terminal),
            .init(pattern: "point[ \\t]+d['’][ \\t]*exclamation", output: "!", role: .terminal),
            .init(pattern: "point[ \\t-]+virgule", output: ";", role: .mark),
            .init(pattern: "deux[ \\t-]+points", output: ":", role: .mark),
            .init(pattern: "virgule", output: ",", role: .mark),
            .init(pattern: "tiret[ \\t]+bas", output: "_", role: .joiner),
            .init(pattern: "trait[ \\t]+d['’][ \\t]*union", output: "-", role: .joiner),
            .init(pattern: "barre[ \\t]+oblique", output: "/", role: .joiner),
            .init(pattern: "tiret", output: "\u{2013}", role: .spaced),
            .init(pattern: "point[ \\t]+final", output: ".", role: .terminal),
            .init(pattern: "point", output: ".", role: .terminal),
        ],
        protected: [
            "\\b(?i:\(frenchDeterminers))[ \\t]*(?i:point)\\b",
            // point de vue, point fort, point d'accord. No `\b` after the
            // apostrophe: Swift's word boundaries don't split "d'accord", so
            // "d['’]\b" never matched and "point d'…" went unprotected.
            "(?i:point)(?=[ \\t]+(?:(?i:de|du|des|commun|fort|faible)\\b|(?i:d)['’]))(?![ \\t]+(?i:d['’][ \\t]*(?:interrogation|exclamation)|de[ \\t]+suspension))",
            "(?i:point)(?=[ \\t]+\\d)",
            "\\d[ \\t]+(?i:virgule)[ \\t]+\\d",
        ]
    )

    private static let spanishDeterminers =
        "el|la|los|las|un|una|unos|este|esta|ese|esa|aquel|del|al|mi|tu|su|nuestro|cada|ningún|en|a"

    private static let spanishTable = CueTable(
        cues: [
            .init(pattern: "punto[ \\t]+y[ \\t]+aparte", output: ".\n\n", role: .lineBreak),
            .init(pattern: "nuevo[ \\t]+párrafo", output: "\n\n", role: .lineBreak),
            .init(pattern: "nueva[ \\t]+línea", output: "\n", role: .lineBreak),
            .init(pattern: "(?:abre|abrir)[ \\t]+paréntesis", output: "(", role: .opener),
            .init(pattern: "(?:cierra|cerrar)[ \\t]+paréntesis", output: ")", role: .closer),
            .init(pattern: "(?:abre|abrir)[ \\t]+comillas", output: "\u{201C}", role: .opener),
            .init(pattern: "(?:cierra|cerrar)[ \\t]+comillas", output: "\u{201D}", role: .closer),
            .init(pattern: "(?:abre|abrir)[ \\t]+(?:signo[ \\t]+de[ \\t]+)?interrogación", output: "\u{00BF}", role: .opener),  // ¿
            .init(pattern: "(?:abre|abrir)[ \\t]+(?:signo[ \\t]+de[ \\t]+)?exclamación", output: "\u{00A1}", role: .opener),   // ¡
            .init(pattern: "(?:cierra|cerrar)[ \\t]+(?:signo[ \\t]+de[ \\t]+)?interrogación|signo[ \\t]+de[ \\t]+interrogación", output: "?", role: .terminal),
            .init(pattern: "(?:cierra|cerrar)[ \\t]+(?:signo[ \\t]+de[ \\t]+)?exclamación|signo[ \\t]+de[ \\t]+exclamación", output: "!", role: .terminal),
            .init(pattern: "puntos[ \\t]+suspensivos", output: "\u{2026}", role: .mark),
            .init(pattern: "punto[ \\t]+y[ \\t]+coma", output: ";", role: .mark),
            .init(pattern: "dos[ \\t]+puntos", output: ":", role: .mark),
            .init(pattern: "coma", output: ",", role: .mark, ambiguous: ["coma"]),   // also the verb ("que coma") and the coma
            .init(pattern: "barra[ \\t]+inclinada", output: "/", role: .joiner),
            .init(pattern: "(?:punto[ \\t]+y[ \\t]+seguido|punto[ \\t]+final)", output: ".", role: .terminal),
            .init(pattern: "punto", output: ".", role: .terminal, ambiguous: ["punto"]),
        ],
        protected: [
            "\\b(?i:\(spanishDeterminers))[ \\t]+(?i:punto|coma)\\b",
            "(?i:punto)(?=[ \\t]+(?i:de|del)\\b)",                              // punto de vista
            "(?i:punto)(?=[ \\t]+\\d)",
            "\\d[ \\t]+(?i:coma)[ \\t]+\\d",
        ]
    )

    private static let italianDeterminers =
        "il|lo|la|i|gli|le|l['’]|un|uno|una|un['’]|questo|quel|quello|del|al|nel|sul|mio|tuo|suo|ogni|nessun|in|a"

    private static let italianTable = CueTable(
        cues: [
            .init(pattern: "nuovo[ \\t]+paragrafo", output: "\n\n", role: .lineBreak),
            .init(pattern: "(?:a[ \\t]+capo|nuova[ \\t]+riga)", output: "\n", role: .lineBreak),
            .init(pattern: "(?:apri|aperta)[ \\t]+parentesi", output: "(", role: .opener),
            .init(pattern: "(?:chiudi|chiusa)[ \\t]+parentesi", output: ")", role: .closer),
            .init(pattern: "(?:apri|aperte)[ \\t]+virgolette", output: "\u{201C}", role: .opener),
            .init(pattern: "(?:chiudi|chiuse)[ \\t]+virgolette", output: "\u{201D}", role: .closer),
            .init(pattern: "puntini(?:[ \\t]+di[ \\t]+sospensione)?", output: "\u{2026}", role: .mark),
            .init(pattern: "punto[ \\t]+(?:interrogativo|di[ \\t]+domanda)", output: "?", role: .terminal),
            .init(pattern: "punto[ \\t]+esclamativo", output: "!", role: .terminal),
            .init(pattern: "punto[ \\t]+e[ \\t]+virgola", output: ";", role: .mark),
            .init(pattern: "due[ \\t]+punti", output: ":", role: .mark),
            .init(pattern: "virgola", output: ",", role: .mark),
            .init(pattern: "trattino", output: "-", role: .joiner),
            .init(pattern: "barra", output: "/", role: .joiner),
            .init(pattern: "punto", output: ".", role: .terminal, ambiguous: ["punto"]),
        ],
        protected: [
            "\\b(?i:\(italianDeterminers))[ \\t]*(?i:punto)\\b",
            "(?i:punto)(?=[ \\t]+(?i:di|del|della)\\b)(?![ \\t]+(?i:di)[ \\t]+(?i:domanda))",   // punto di vista
            "(?i:punto)(?=[ \\t]+\\d)",
            "\\d[ \\t]+(?i:virgola)[ \\t]+\\d",
            "(?i:a)[ \\t]+(?i:capo)(?=[ \\t]+(?i:di|del|della|dello|dei|degli|delle)\\b)",  // a capo del progetto
        ]
    )

    private static let portugueseDeterminers =
        "o|a|os|as|um|uma|este|esta|esse|essa|aquele|do|da|no|na|ao|meu|teu|seu|nosso|cada|nenhum|em"

    private static let portugueseTable = CueTable(
        cues: [
            .init(pattern: "novo[ \\t]+parágrafo", output: "\n\n", role: .lineBreak),
            .init(pattern: "nova[ \\t]+linha", output: "\n", role: .lineBreak),
            .init(pattern: "(?:abre|abrir)[ \\t]+parêntese(?:s)?", output: "(", role: .opener),
            .init(pattern: "(?:fecha|fechar)[ \\t]+parêntese(?:s)?", output: ")", role: .closer),
            .init(pattern: "(?:abre|abrir)[ \\t]+aspas", output: "\u{201C}", role: .opener),
            .init(pattern: "(?:fecha|fechar)[ \\t]+aspas", output: "\u{201D}", role: .closer),
            .init(pattern: "reticências", output: "\u{2026}", role: .mark),
            .init(pattern: "ponto[ \\t]+de[ \\t]+interrogação", output: "?", role: .terminal),
            .init(pattern: "ponto[ \\t]+de[ \\t]+exclamação", output: "!", role: .terminal),
            .init(pattern: "ponto[ \\t]+e[ \\t]+vírgula", output: ";", role: .mark),
            .init(pattern: "dois[ \\t]+pontos", output: ":", role: .mark),
            .init(pattern: "vírgula", output: ",", role: .mark),
            .init(pattern: "travessão", output: "\u{2014}", role: .spaced),
            .init(pattern: "hífen", output: "-", role: .joiner),
            .init(pattern: "barra", output: "/", role: .joiner),
            .init(pattern: "ponto[ \\t]+final", output: ".", role: .terminal),
            .init(pattern: "ponto", output: ".", role: .terminal),
        ],
        protected: [
            "\\b(?i:\(portugueseDeterminers))[ \\t]+(?i:ponto)\\b",
            "(?i:ponto)(?=[ \\t]+(?i:de|do|da)\\b)(?![ \\t]+(?i:de)[ \\t]+(?i:interrogação|exclamação))",   // ponto de vista
            "(?i:ponto)(?=[ \\t]+\\d)",
            "\\d[ \\t]+(?i:vírgula)[ \\t]+\\d",
        ]
    )

    // MARK: - Applying a table

    /// One compiled cue: the role decides what it absorbs either side.
    struct CompiledCue {
        let regex: Regex<AnyRegexOutput>
        let output: String
        /// For an ambiguous cue, the shapes still converted when deferring,
        /// because the recogniser or the model already set the word apart
        /// from its sentence (see `applyDetached`).
        let detached: DetachedCue?
        var ambiguous: Bool { detached != nil }
    }

    struct DetachedCue {
        /// The word as a sentence of its own: "Дякую. Крапка. Побачимося".
        let ownSentence: Regex<AnyRegexOutput>
        /// The word after a comma, ending the dictation: "Hvala na pomoći, točka."
        let commaAtEnd: Regex<AnyRegexOutput>
    }

    struct CompiledTable {
        let cues: [CompiledCue]
        let protected: [Regex<AnyRegexOutput>]
    }

    /// Every pattern compiled once. A pattern that fails to compile would make
    /// `try? Regex` hand back nil and its cue silently never fire, so
    /// `compileFailures` exists for scratch/spoken-cues-check to assert none do.
    nonisolated(unsafe) private static let compiled: [DictationLanguage: CompiledTable] = {
        var out: [DictationLanguage: CompiledTable] = [:]
        for language in localisedCueLanguages {
            guard let table = table(for: language) else { continue }
            out[language] = CompiledTable(
                cues: table.cues.compactMap { cue in
                    (try? Regex(source(for: cue)).ignoresCase()).map {
                        CompiledCue(regex: $0, output: cue.output, detached: cue.ambiguous.isEmpty ? nil : detachedCue(for: cue))
                    }
                },
                protected: table.protected.compactMap { try? Regex($0) }
            )
        }
        return out
    }()

    /// The cue words in `language`'s table (and its companions') that are also
    /// everyday words, with the mark each stands for: what an LLM pass is told
    /// to decide from context. Empty for a language without any.
    static func ambiguousCueWords(for language: DictationLanguage,
                                  among languages: [DictationLanguage] = []) -> [(word: String, mark: String)] {
        var out: [(word: String, mark: String)] = []
        for candidate in [language] + companionCueLanguages(of: language, among: languages) {
            for cue in table(for: candidate)?.cues ?? [] {
                for word in cue.ambiguous where !out.contains(where: { $0.word == word }) {
                    out.append((word, cue.output))
                }
            }
        }
        return out
    }

    /// The formatter-prompt rule for `ambiguousCueWords`: which words to judge
    /// and how. Nil when the language has none, so no prompt grows a rule it
    /// can't use.
    ///
    /// `standalone` is for a prompt with no spoken-punctuation rule of its own
    /// to point back to — the iOS tidy pass, which only removes fillers.
    static func ambiguousCuePromptRule(for language: DictationLanguage,
                                       among languages: [DictationLanguage] = [],
                                       standalone: Bool = false) -> String? {
        let words = ambiguousCueWords(for: language, among: languages)
        guard !words.isEmpty else { return nil }
        let list = words.map { "\"\($0.word)\" → \"\($0.mark)\"" }.joined(separator: " ; ")
        let name = language.label
        let lead = standalone
            ? "the speaker may say these \(name) words to dictate punctuation: \(list)."
            : "rule 1 applies to these \(name) words too: \(list)."
        return """
        SPOKEN PUNCTUATION IN \(name.uppercased()): \(lead) \
        Each is also an ordinary \(name) word, so decide from the sentence. Said after a finished thought, where the sentence ends, it is the mark: replace the word with it. \
        When it belongs to the sentence (a thing described, pointed at or talked about), it is a word: keep it exactly. \
        The text stays in \(name): never translate any of it.
        """
    }

    /// Patterns that don't compile, as "<language>: <pattern>". Empty when
    /// every table is sound.
    static var compileFailures: [String] {
        var failures: [String] = []
        for language in localisedCueLanguages {
            guard let table = table(for: language) else { continue }
            for cue in table.cues where (try? Regex(source(for: cue))) == nil
                || (!cue.ambiguous.isEmpty && detachedCue(for: cue) == nil) {
                failures.append("\(language.rawValue): \(cue.pattern)")
            }
            for pattern in table.protected where (try? Regex(pattern)) == nil {
                failures.append("\(language.rawValue): \(pattern)")
            }
        }
        return failures
    }

    /// The full regex for a cue: the phrase between word boundaries, plus
    /// whatever its role absorbs. The recogniser's guessed punctuation beside a
    /// spoken cue is what's absorbed — the spoken mark wins.
    private static func source(for cue: LocalisedCue) -> String {
        let phrase = "\\b(?:\(cue.pattern))\\b"
        let trailingStray = "[,;:]?"
        switch cue.role {
        case .mark:      return "[ \\t]*[,;:]?[ \\t]*\(phrase)[,;:.]?"   // "zarez. Otvorena": the guessed stop goes too
        case .terminal:  return "[ \\t]*[,;:.?!]?[ \\t]*\(phrase)[,;:.]?"
        case .opener:    return "\(phrase)[,;:]?[ \\t]*"
        case .closer:    return "[ \\t]*[,;:]?[ \\t]*\(phrase)\(trailingStray)"
        case .joiner:    return "[ \\t]*\(phrase)-?[ \\t]*"
        case .spaced:    return "[ \\t]*[,;:]?[ \\t]*\(phrase)[-,;:]?[ \\t]*"
        case .lineBreak: return "[ \\t]*[,;:]?[ \\t]*\(phrase)[,;:.]?[ \\t]*"
        }
    }

    private static func detachedCue(for cue: LocalisedCue) -> DetachedCue? {
        let word = "\\b(?:\(cue.pattern))\\b"
        guard let own = try? Regex("([.?!])[ \\t]*\(word)[.]?(?=[ \\t]*$|[ \\t]*\\n|[ \\t]+(?-i:\\p{Lu}))").ignoresCase(),
              let comma = try? Regex("[ \\t]*,[ \\t]*\(word)[.]?[ \\t]*$").ignoresCase()
        else { return nil }
        return DetachedCue(ownSentence: own, commaAtEnd: comma)
    }

    /// The deferring pass's conversions. A noun doesn't stand apart like
    /// these, with two exceptions they guard: a one-word sentence after a
    /// question keeps the question's own mark ("Kursor? Kropka." keeps its
    /// "?"), and a list that ends in the noun ("kwadrat, koło, kropka.") isn't
    /// a cue after a comma, so the comma shape only fires when nothing before
    /// it in its sentence is another comma, colon or semicolon.
    private static func applyDetached(_ cue: DetachedCue, output: String, to text: String) -> String {
        var s = text.replacing(cue.ownSentence) { match in
            let before = match.output[1].substring.map(String.init) ?? "."
            return before == "." ? output : before
        }
        if let match = s.firstMatch(of: cue.commaAtEnd) {
            let head = s[..<match.range.lowerBound]
            let sentence = head[(head.lastIndex(where: { ".?!\n".contains($0) }).map { head.index(after: $0) } ?? head.startIndex)...]
            if !sentence.contains(where: { ",:;".contains($0) }) {
                s = String(head) + output
            }
        }
        return s
    }

    /// Lift the language's protected phrases out (into the same placeholders
    /// the English named-cue guard uses), then substitute its cues in order.
    static func applyLocalisedCues(to text: String, language: DictationLanguage, deferAmbiguous: Bool = false,
                                   lifted: inout [String]) -> String {
        guard let table = compiled[language] else { return text }
        var s = text
        for regex in table.protected {
            s = s.replacing(regex) { match in
                lifted.append(String(match.output[0].substring ?? ""))
                return placeholder(lifted.count - 1)
            }
        }
        // A spaced dash needs its spaces back; everything else's output is
        // already exactly what should sit there.
        for cue in table.cues {
            let output = cue.output == "\u{2013}" || cue.output == "\u{2014}" ? " \(cue.output) " : cue.output
            if deferAmbiguous, let detached = cue.detached {
                s = applyDetached(detached, output: output, to: s)
            } else {
                s = s.replacing(cue.regex) { _ in output }
            }
        }
        return s
    }
}

extension DictationLanguage {
    /// The NaturalLanguage framework's name for this language. The same ISO
    /// code except Norwegian, which NaturalLanguage only knows as Bokmål.
    var nlLanguage: NLLanguage? {
        switch self {
        case .auto: return nil
        case .norwegian: return .norwegian      // "nb"
        default: return NLLanguage(rawValue: rawValue)
        }
    }

    init?(nlLanguage: NLLanguage) {
        if nlLanguage == .norwegian { self = .norwegian; return }
        guard let match = DictationLanguage(rawValue: nlLanguage.rawValue), match != .auto else { return nil }
        self = match
    }
}
