import Foundation

/// Matches one live-preview snapshot's words to the previous one's.
///
/// Each re-decode can revise any word, not only the newest: "Um" can turn into
/// "Ah" while a new word lands at the end. Keeping just the unchanged head and
/// tail re-made every word between two such edits, so the whole preview blinked
/// out and faded back in.
enum TranscriptAlignment {
    /// For each new word, the index of the old word it continues, or nil when
    /// it's an addition. Unchanged words match themselves; between those,
    /// revised words pair up in order. Indices only ever increase.
    static func sources(old: [String], new: [String]) -> [Int?] {
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in new.difference(from: old) {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var result: [Int?] = []
        var o = 0, n = 0
        while n < new.count {
            // A run of edits: removals and insertions between two kept words.
            while n < new.count, inserted.contains(n) {
                if o < old.count, removed.contains(o) { result.append(o); o += 1 } else { result.append(nil) }
                n += 1
            }
            while o < old.count, removed.contains(o) { o += 1 }
            if n < new.count { result.append(o); o += 1; n += 1 }
        }
        return result
    }
}
