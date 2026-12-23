import Foundation

/// Puts back brackets a formatting pass dropped.
///
/// `SpokenCues` turns "open brackets … close brackets" into the marks before
/// any model runs, and small models then tidy them away: Gemma 4 E2B gave
/// "Ask Priya (the new designer), about the logo." back with commas instead.
/// The words are all still there, so no other check notices. Someone who said
/// "open brackets" wants brackets, and where they go is known exactly, so this
/// is repaired rather than asked for in the prompt.
///
/// Not for Translate (the words change) or Custom (the user's prompt decides).
/// `scratch/bracket-keeper-check` runs it over hand-made cases and models.
enum BracketKeeper {
    private static let closers: [Character: Character] = ["(": ")", "[": "]", "{": "}"]
    private static let fillers: Set<String> = ["um", "umm", "uh", "uhh", "er", "erm", "ah", "hmm", "mm", "mhm"]

    /// `output` with every bracket pair of `input` in it, unchanged when none
    /// was lost; nil when a pair is gone and its words can't be found, so the
    /// caller should treat the output as failed.
    static func restore(input: String, output: String) -> String? {
        let pairs = pairs(in: input)
        guard !pairs.isEmpty else { return output }
        let kept = closers.allSatisfy { open, close in
            let wanted = pairs.filter { $0.open == open }.count
            return output.filter { $0 == open }.count >= wanted && output.filter { $0 == close }.count >= wanted
        }
        if kept { return output }

        var out = Array(output)
        let source = Array(input)
        for pair in pairs {   // innermost first
            guard let close = closers[pair.open] else { continue }
            let content = words(source, in: pair.start + 1..<pair.end)
            guard !content.isEmpty else {
                // "()": nothing to find it by.
                if String(out).contains("\(pair.open)\(close)") { continue }
                return nil
            }
            let all = words(out, in: 0..<out.count)
            let needle = content.map(\.text), hay = all.map(\.text)
            guard hay.count >= needle.count else { return nil }
            // The same words can occur twice; take the one nearest where they were said.
            let expected = words(source, in: 0..<pair.start).count
            let found = (0...(hay.count - needle.count))
                .filter { Array(hay[$0..<$0 + needle.count]) == needle }
                .min { abs($0 - expected) < abs($1 - expected) }
            guard let found else { return nil }
            var start = all[found].range.lowerBound
            var end = all[found + needle.count - 1].range.upperBound

            // Around a nested pair, go outside the inner marks.
            let nested = source[pair.start + 1..<pair.end].contains { closers[$0] != nil }
            func isOpen(_ c: Character) -> Bool { closers[c] != nil }
            func isClose(_ c: Character) -> Bool { closers.values.contains(c) }
            if nested {
                while start > 0, isOpen(out[start - 1]), out[start - 1] != pair.open { start -= 1 }
                while end < out.count, isClose(out[end]), out[end] != close { end += 1 }
            }
            // Punctuation said inside the brackets stays inside.
            if let last = source[pair.start + 1..<pair.end].last(where: { !$0.isWhitespace }), ".?!…".contains(last) {
                while end < out.count, ".?!…".contains(out[end]) { end += 1 }
            }
            let hasOpen = start > 0 && out[start - 1] == pair.open
            let hasClose = end < out.count && out[end] == close

            if !hasClose {
                // A comma standing in for the closer.
                let after = source[(pair.end + 1)...].first
                if end < out.count, out[end] == ",", after != "," { out.remove(at: end) }
                out.insert(close, at: end)
            }
            if !hasOpen {
                out.insert(pair.open, at: start)
                // And one standing in for the opener.
                var before = start
                while before > 0, out[before - 1] == " " { before -= 1 }
                if before > 0, out[before - 1] == ",", before < start { out.remove(at: before - 1) }
            }
        }
        return String(out)
    }

    private struct Pair { let open: Character; let start: Int; let end: Int }

    /// Matched pairs, innermost first.
    private static func pairs(in text: String) -> [Pair] {
        var stack: [(Character, Int)] = [], found: [Pair] = []
        for (i, c) in text.enumerated() {
            if closers[c] != nil { stack.append((c, i)) }
            else if let last = stack.last, closers[last.0] == c {
                stack.removeLast()
                found.append(Pair(open: last.0, start: last.1, end: i))
            }
        }
        return found
    }

    /// Lowercased words with their positions, without the changes a formatter
    /// is meant to make: fillers, apostrophes and stuttered repeats don't count.
    private static func words(_ text: [Character], in range: Range<Int>) -> [(text: String, range: Range<Int>)] {
        var out: [(text: String, range: Range<Int>)] = []
        var i = range.lowerBound
        while i < range.upperBound {
            guard text[i].isLetter || text[i].isNumber else { i += 1; continue }
            let start = i
            var word = "", end = i
            while i < range.upperBound {
                if text[i].isLetter || text[i].isNumber { word.append(text[i]); end = i + 1 }
                else if text[i] != "'" && text[i] != "\u{2019}" { break }
                i += 1
            }
            word = word.lowercased()
            if fillers.contains(word) { continue }
            if let last = out.last, last.text == word { out[out.count - 1].range = last.range.lowerBound..<end; continue }
            out.append((word, start..<end))
        }
        return out
    }
}
