import Foundation

/// Small vision models get stuck, describing a window as "Attachment:
/// Attachment: Attachment: …" for a page. That would reach the assistant as
/// what's on screen, and slows its answer.
enum RepeatedText {
    /// Longest stuck phrase looked for, in words.
    private static let longestPhrase = 12
    /// How many times in a row counts as stuck. A single word needs more: a
    /// table can hold a run of the same figure.
    private static func limit(_ words: Int) -> Int { words == 1 ? 5 : 3 }

    /// Leaves one copy of anything repeated over and over, and everything else
    /// as it was.
    static func collapsing(_ text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        var out = "", copied = text.startIndex, i = 0
        while i < words.count {
            var run: (phrase: Int, end: Int)?
            for phrase in 1...longestPhrase where i + phrase * limit(phrase) <= words.count {
                var end = i + phrase
                while end + phrase <= words.count,
                      words[end..<end + phrase].elementsEqual(words[i..<i + phrase]) { end += phrase }
                if (end - i) / phrase >= limit(phrase) { run = (phrase, end); break }
            }
            guard let run else { i += 1; continue }
            out += text[copied..<words[i + run.phrase - 1].endIndex]
            copied = words[run.end - 1].endIndex
            i = run.end
        }
        return out + text[copied...]
    }
}
