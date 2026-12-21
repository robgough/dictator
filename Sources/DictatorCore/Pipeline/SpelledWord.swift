import Foundation

/// A dictation that is one word spelled out letter by letter: select a
/// misheard word, say "K-E-R-R-I-G-A-N", and the word is replaced.
///
/// Parakeet writes a spelled word as a hyphenated run ("S-I-O-B-H-A-N"),
/// sometimes space- or comma-separated, sometimes after the word "spelled",
/// which it keeps ("Spelled K-E-R-R-I-G-A-N."). After a spelling word, NATO
/// words ("alpha bravo") count as their letters; without one they don't,
/// because "Golf Hotel" over a selected word is a phrase, not a spelling.
/// A bare run needs three letters for the same reason: "A-I" is a word.
///
/// Only a *whole* dictation counts, and callers fire it only when a single
/// word is selected or the dictation starts with a spelling word ("spell",
/// "buchstabiert", "épelé"…). Without either, "U-S-A" stays as dictated
/// rather than becoming "Usa".
///
/// Measured limit: German letter names ("Be, U, Ce, Ha") come back from
/// Parakeet as single letters, often the wrong ones — E as A, F as S, G as
/// J, I as A — and almost never as the names, so there's nothing for a
/// mapping to catch (scratch/german-spelling-check: 9 German voices, both
/// Parakeet models, whole words exact in about 9% of clips; a full
/// letter-name mapping moved that by two clips and broke 37 others). Those
/// wrong letters still parse, so a German-style spelling can replace the
/// selection with the wrong word.
///
/// Pure and dependency-free: it's compiled into the keyboard extension too,
/// which is the only place on iOS that can see the selection.
enum SpelledWord {
    struct Parsed: Equatable {
        /// The letters, as recognised (usually upper case).
        let letters: String
        /// The dictation opened with a spelling word.
        let prefixed: Bool
    }

    static let minimumLetters = 2
    /// Without a spelling word, a shorter run is too likely to be an
    /// abbreviation said on purpose ("A-I", "T-V").
    static let minimumBareLetters = 3
    static let maximumLetters = 40

    /// "spelled", "spell it", "buchstabiert"… in each language with a cue
    /// table, followed by an optional colon or comma.
    private static let prefixes: Set<String> = [
        "spell", "spelled", "spelt", "spelling",
        "buchstabiert", "buchstabieren", "buchstabiere",
        "épelé", "épeler", "épelez", "épelle",
        "deletreado", "deletrear", "deletreo", "deletrea",
        "compitato", "compitare", "compito", "compita",
        "soletrado", "soletrar", "soletro", "soletra",
    ]

    private static let nato: [String: Character] = [
        "alpha": "A", "alfa": "A", "bravo": "B", "charlie": "C", "delta": "D",
        "echo": "E", "foxtrot": "F", "golf": "G", "hotel": "H", "india": "I",
        "juliet": "J", "juliett": "J", "kilo": "K", "lima": "L", "mike": "M",
        "november": "N", "oscar": "O", "papa": "P", "quebec": "Q", "romeo": "R",
        "sierra": "S", "tango": "T", "uniform": "U", "victor": "V",
        "whiskey": "W", "whisky": "W", "xray": "X", "yankee": "Y", "zulu": "Z",
    ]

    /// The spelled word in `text`, or nil when the dictation is anything else.
    static func parse(_ text: String) -> Parsed? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = s.last, ".!?…".contains(last) { s.removeLast() }
        s = s.replacingOccurrences(of: "x-ray", with: "xray", options: .caseInsensitive)

        var tokens = s.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "," || $0 == "." || $0 == ":" })
            .map(String.init)
        var prefixed = false
        if let first = tokens.first, prefixes.contains(first.lowercased()) {
            prefixed = true
            tokens.removeFirst()
            if tokens.first?.lowercased() == "it" { tokens.removeFirst() }   // "spell it"
        }
        let minimum = prefixed ? minimumLetters : minimumBareLetters
        guard (minimum...maximumLetters).contains(tokens.count) else { return nil }

        var letters = ""
        for token in tokens {
            if token.count == 1, let c = token.first, c.isLetter {
                letters.append(c)
            } else if prefixed, let c = nato[token.lowercased()] {
                letters.append(c)
            } else {
                return nil
            }
        }
        return Parsed(letters: letters, prefixed: prefixed)
    }

    /// True for a selection that is one word: what a spelled word replaces.
    static func isSingleWord(_ selection: String?) -> Bool {
        guard let selection else { return false }
        let core = selection.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return !core.isEmpty && core.count <= maximumLetters * 2
            && !core.contains(where: { $0.isWhitespace })
            && core.contains(where: \.isLetter)
    }

    /// The letters cased like the word they replace: "NASA" stays capitals,
    /// "Smith" gets a capital, "colour" stays lower case. With nothing to go
    /// on, a capital — what's spelled out is usually a name.
    static func cased(_ letters: String, like selection: String?) -> String {
        let lower = letters.lowercased()
        let titled = lower.prefix(1).uppercased() + lower.dropFirst()
        guard let selection, isSingleWord(selection) else { return titled }
        let selected = selection.filter(\.isLetter)
        if selected.count >= 2, selected.allSatisfy(\.isUppercase) { return letters.uppercased() }
        if selected.first?.isUppercase == true { return titled }
        return lower
    }

    /// The word to deliver, or nil to leave the dictation alone: a spelled
    /// run replaces a selected single word, or stands alone when prefixed.
    static func resolve(_ text: String, selection: String?) -> String? {
        guard let parsed = parse(text) else { return nil }
        let hasWord = isSingleWord(selection)
        guard hasWord || parsed.prefixed else { return nil }
        return cased(parsed.letters, like: hasWord ? selection : nil)
    }

    /// The joiner's spacing around a spelled word, with the word's own casing
    /// put back: "Siobhan" mid-sentence is still a name.
    static func restoringCase(of word: String, in joined: String) -> String {
        guard let range = joined.range(of: word, options: .caseInsensitive) else { return joined }
        return joined.replacingCharacters(in: range, with: word)
    }
}
