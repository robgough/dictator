import Foundation

/// Finds words in a dictation that sound like an uncommon word on screen.
/// Pure text work, so `scratch/word-trial-check` can run it without the app.
enum ScreenWords {
    struct Match: Equatable, Sendable {
        /// What was delivered ("quill fern").
        let heard: String
        /// The spelling on screen ("Quillfern").
        let word: String
        /// Same letters, so only capitals or spacing would change.
        let sameLetters: Bool
    }

    /// Distinct words in `text` that could be worth learning. Whether each is
    /// an everyday word is the caller's question: it needs the system
    /// dictionary, which answers a whole list at once.
    static func candidates(in text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for var word in words(text) {
            for ending in ["'s", "\u{2019}s"] where word.hasSuffix(ending) { word.removeLast(2) }
            guard (4...30).contains(word.count), word.allSatisfy(\.isLetter),
                  seen.insert(word).inserted else { continue }
            out.append(word)
        }
        return out
    }

    /// Every span of one to three words that sounds like one of `terms` and
    /// isn't already spelled that way. Spans are joined before comparing, since
    /// a name the speech model doesn't know often comes out as several words.
    static func matches(in text: String, terms: [String]) -> [Match] {
        var byKey: [String: [PhoneticKey.Pattern]] = [:]
        var spelling: [String: [String]] = [:]
        for term in terms {
            let pattern = PhoneticKey.Pattern(term)
            guard pattern.isUsable else { continue }
            let key = PhoneticKey.metaphonePhrase(term)
            byKey[key, default: []].append(pattern)
            spelling[key, default: []].append(term)
        }
        guard !byKey.isEmpty else { return [] }
        let onScreen = Set(terms)

        var out: [Match] = []
        // A full stop or a line break separates utterances: never join across.
        for sentence in text.split(whereSeparator: { ".,;:!?\n()[]\"".contains($0) }) {
            let tokens = words(String(sentence))
            for start in tokens.indices {
                for length in 1...3 where start + length <= tokens.count {
                    let span = tokens[start..<(start + length)]
                    let joined = span.joined()
                    guard let patterns = byKey[PhoneticKey.metaphonePhrase(joined)] else { continue }
                    let heard = span.joined(separator: " ")
                    // Already a word on screen, spelled exactly like this.
                    if length == 1, onScreen.contains(heard) { continue }
                    let terms = spelling[PhoneticKey.metaphonePhrase(joined)] ?? []
                    for (pattern, word) in zip(patterns, terms) where word != heard && pattern.matches(joined) {
                        let match = Match(heard: heard, word: word,
                                          sameLetters: PhoneticKey.normalizedLetters(joined)
                                              == PhoneticKey.normalizedLetters(word))
                        if !out.contains(match) { out.append(match) }
                    }
                }
            }
        }
        return out
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "\u{2019}" }).map(String.init)
    }
}
