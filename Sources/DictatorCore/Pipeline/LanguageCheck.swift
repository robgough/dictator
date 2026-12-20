import Foundation
import NaturalLanguage

/// Did a formatting pass hand the dictation back in a different language?
///
/// Small models — Apple's on-device model and Qwen 3.5 2B most of all — turn a
/// short non-English dictation into English ("Dank je voor de hulp." comes back
/// "Thanks for the help."), with or without anything in the prompt about
/// language. Every other gate misses it: under 40 words the content gate only
/// checks numbers, and a faithful translation keeps the length.
///
/// `scratch/language-check` (December 2026): over formatter outputs from 8
/// engines — 26 short dictations in 15 languages, 46 in German, French,
/// Spanish, Italian, Portuguese and Catalan, 180 short English ones — it caught
/// 112 of 113 translations and raised no false alarm in 1,031 faithful outputs,
/// nor in 25 hard cases (English names inside Russian, a Greek word quoted in
/// English, half-German half-English, Danish beside Norwegian, "one two three"
/// → "1, 2, 3"). The miss was a two-word "Thank you." — too short to tell —
/// which is why short text is let through rather than guessed at. A partial
/// translation ("La réunion est Thursday at 3 PM") also gets through.
///
/// Never used on a Translate pass, whose job is to change the language, on a
/// Custom one, whose prompt may ask it to, or when the user's own instructions
/// might ask for another language (`instructionsMayChangeLanguage`).
enum LanguageCheck {
    /// Below this many words neither side carries enough evidence; a pass that
    /// mangles a two-word dictation is the content gate's problem, not this one's.
    static let minWords = 3

    /// The recogniser's top guess for the input must be at least this sure,
    /// and so must its top guess for the output.
    static let minConfidence = 0.5

    /// What the output's recogniser may still give the input's language before
    /// it counts as "the same language" — kept low because near-neighbours
    /// (Croatian/Bosnian/Serbian, Czech/Slovak, Norwegian/Danish) share
    /// probability, and a faithful Croatian output can read as part Bosnian.
    static let sameLanguageFloor = 0.1

    /// True when `output` is not in `input`'s language: it changed alphabet
    /// (Greek or Cyrillic came back in Latin letters — translated or
    /// transliterated), lost every letter (a dictation answered with an emoji),
    /// or reads confidently as another language.
    static func changedLanguage(input: String, output: String) -> Bool {
        let inputWords = letterWords(input)
        guard inputWords >= minWords else { return false }

        // A sentence of words replaced with nothing but an emoji or a mark.
        // Digits count as words here: "one two three" → "1, 2, 3" is right.
        if !output.contains(where: { $0.isLetter || $0.isNumber }) { return true }

        let inScript = dominantScript(input), outScript = dominantScript(output)
        if let inScript, let outScript, inScript != outScript { return true }

        guard letterWords(output) >= minWords else { return false }
        let inHyp = hypotheses(input), outHyp = hypotheses(output)
        guard let (inLang, inP) = top(inHyp), inP >= minConfidence,
              let (_, outP) = top(outHyp), outP >= minConfidence else { return false }
        return (outHyp[inLang] ?? 0) < sameLanguageFloor
    }

    /// Whether the user's own instructions (a mode's, or the global ones) may
    /// ask for another language — "always write in English", "auf Englisch",
    /// "translate to Spanish". Then a change of language is what they asked
    /// for, and the check stands aside. Deliberately broad: a false "yes" only
    /// loses the check for that user, a false "no" reverts every dictation.
    static func instructionsMayChangeLanguage(_ instructions: String) -> Bool {
        let words = instructions.lowercased().split(whereSeparator: { !$0.isLetter })
        return words.contains { word in
            translateStems.contains(where: word.hasPrefix) || shortLanguageNames.contains(String(word))
                || languageNameStems.contains(where: word.hasPrefix)
        }
    }

    /// "translate" in the languages people write instructions in.
    private static let translateStems = ["translat", "übersetz", "tradu", "vertaal", "översätt", "oversæt",
                                         "overset", "tłumacz", "přelož", "prelož", "перевед", "перевод",
                                         "переклад", "μετάφρ"]

    /// Every language's name in every one of those languages ("english",
    /// "englisch", "anglais", "английск…"), cut short so inflections match
    /// ("по-английски", "auf Englisch"), matched only at the start of a word
    /// and never shorter than five letters, so "lett" doesn't fire on
    /// "letter" or "dans" on every French sentence.
    private static let languageNameStems: Set<String> = languageNames.long

    /// Names under five letters ("rus", "lett", "tysk") match only as a whole
    /// word: as a prefix they'd fire on "rust" and "letter".
    private static let shortLanguageNames: Set<String> = languageNames.short

    private static let languageNames: (long: Set<String>, short: Set<String>) = {
        let codes = ["en", "de", "fr", "es", "it", "pt", "nl", "pl", "cs", "sk", "sl", "hr", "sr", "bs",
                     "bg", "ru", "uk", "el", "ro", "hu", "fi", "sv", "da", "nb", "ca", "et", "lv", "lt",
                     "mt", "ga", "ja", "zh", "ko"]
        var long: Set<String> = [], short: Set<String> = []
        for display in codes {
            let locale = Locale(identifier: display)
            for target in codes {
                guard let name = locale.localizedString(forLanguageCode: target)?.lowercased() else { continue }
                for part in name.split(whereSeparator: { !$0.isLetter }) {
                    let letters = Array(part)
                    if letters.count < 5 { short.insert(String(part)) }
                    else { long.insert(String(letters.prefix(max(5, letters.count - 2)))) }
                }
            }
        }
        return (long, short)
    }()

    // MARK: - Pieces

    private static func letterWords(_ s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace })
            .filter { $0.contains(where: \.isLetter) }
            .count
    }

    private static func hypotheses(_ s: String) -> [NLLanguage: Double] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(s)
        return recognizer.languageHypotheses(withMaximum: 30)
    }

    private static func top(_ h: [NLLanguage: Double]) -> (NLLanguage, Double)? {
        h.max { $0.value < $1.value }.map { ($0.key, $0.value) }
    }

    enum Script { case latin, greek, cyrillic, other }

    /// The alphabet most of the letters are in, or nil when there are too few
    /// to say. Only Latin, Greek and Cyrillic are told apart: those are the
    /// scripts of the languages Dictator formats, and the change that matters is
    /// one of them coming back as Latin.
    static func dominantScript(_ s: String) -> Script? {
        var counts: [Script: Int] = [:]
        for scalar in s.unicodeScalars where scalar.properties.isAlphabetic {
            let v = scalar.value
            let script: Script
            switch v {
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF: script = .latin
            case 0x370...0x3FF, 0x1F00...0x1FFF: script = .greek
            case 0x400...0x52F: script = .cyrillic
            default: script = .other
            }
            counts[script, default: 0] += 1
        }
        let total = counts.values.reduce(0, +)
        guard total >= 4, let best = counts.max(by: { $0.value < $1.value }),
              Double(best.value) / Double(total) >= 0.8 else { return nil }
        return best.key
    }
}
