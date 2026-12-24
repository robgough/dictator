import AppKit
import Foundation

/// A silent trial of fixing uncommon words from what's on screen and from the
/// user's own corrections. It notes what it *would* have changed and never
/// touches the text.
///
/// Off unless `WordTrialUntil` holds a future date, so it ends by itself:
///
///     defaults write net.robgough.Dictator WordTrialUntil -date "2026-12-31 23:59:00 +0000"
///
/// Notes go to `word-trial.jsonl` in Application Support, which isn't synced:
/// the words themselves, the app and counts, never the text around them.
/// Nothing here adds a dictionary rule or a suggestion.
@MainActor
final class WordTrial {
    static let shared = WordTrial()

    static var isActive: Bool {
        ((UserDefaults.standard.object(forKey: "WordTrialUntil") as? Date) ?? .distantPast) > Date()
    }

    /// One line of the notes. `kind` says which fields are filled in:
    /// "screen" and "pair" are changes it would have made, "edit" is a
    /// correction the user made, "window" is what could be read.
    private struct Note: Codable {
        var kind: String
        var date = Date()
        var dictation: UUID
        var app: String?
        var heard: String?
        var word: String?
        /// Where the spelling came from: "field", "window" or "image".
        var sources: [String]?
        var sameLetters: Bool?
        /// Every word of `heard` is in the system dictionary: the "century" to
        /// "Sentry" kind of mistake, and also "quill fern" to "Quillfern".
        var heardIsOrdinary: Bool?
        /// How sure the speech model was of `heard`, at its least certain word.
        /// The likely rule is to change only words under 0.9.
        var confidence: Float?
        /// `DocumentTerms` would have offered it to the formatter too.
        var isDistinctive: Bool?
        /// Days on which the user made this correction before.
        var days: Int?
        /// "made" (the user then made this very change), "changed" (to
        /// something else), "left", or "unseen" when the field couldn't be read.
        var outcome: String?
        var looksLikeCorrection: Bool?
        /// Seen in two reads running, so not a half-typed word.
        var settled: Bool?
        var otherEdits: Int?
        var characters: Int?
        var elements: Int?
        var milliseconds: Int?
        var stopped: String?
        var fieldTerms: Int?
        var windowTerms: Int?
        var imageTerms: Int?
        var imageTermsInWindow: Int?
        var uncommonWords: Int?
    }

    private var waiting: [UUID: [Note]] = [:]
    /// Watches that ended before the notes for their dictation were ready.
    private var ended: [UUID: (edits: [CorrectionDiff.Change]?, settled: Bool)] = [:]
    private lazy var pairs: [String: (heard: String, word: String, days: Set<String>)] = loadPairs()

    private init() {}

    /// Work out what would have changed in a dictation that's just landed.
    func delivered(id: UUID, text: String, app: String?, window: Task<AXWindowReader.Reading, Never>?,
                   fieldTerms: [String], imageTerms: [String], confidence: [String: Float], isEnglish: Bool, watched: Bool) {
        guard Self.isActive else { return }
        if !watched { ended[id] = (nil, false) }
        Task { @MainActor in
            let reading = await window?.value ?? AXWindowReader.Reading(stopped: "not read")
            let windowWords = Set(ScreenWords.candidates(in: reading.text))
            let distinctive = DocumentTerms.distinctiveTerms(in: reading.text)
            let all = Array(windowWords.union(ScreenWords.candidates(in: (fieldTerms + imageTerms).joined(separator: " "))))
            let ordinary = await Self.ordinaryInBackground(all.map { $0.lowercased() })
            let uncommon = all.filter {
                !ordinary.contains($0.lowercased()) || $0.dropFirst().contains(where: \.isUppercase) && $0 != $0.uppercased()
            }

            var notes = [Note(kind: "window", dictation: id, app: app,
                              characters: reading.text.count, elements: reading.elements,
                              milliseconds: Int(reading.seconds * 1000), stopped: reading.stopped,
                              fieldTerms: fieldTerms.count, windowTerms: distinctive.count,
                              imageTerms: imageTerms.count,
                              imageTermsInWindow: imageTerms.filter { reading.text.localizedCaseInsensitiveContains($0) }.count,
                              uncommonWords: uncommon.count)]

            // The sound keys are English-only.
            if isEnglish {
                let found = await Task.detached(priority: .utility) {
                    ScreenWords.matches(in: text, terms: uncommon)
                }.value
                let fieldSet = Set(ScreenWords.words(fieldTerms.joined(separator: " ")))
                let imageSet = Set(ScreenWords.words(imageTerms.joined(separator: " ")))
                for match in found.prefix(20) {
                    notes.append(Note(
                        kind: "screen", dictation: id, app: app, heard: match.heard, word: match.word,
                        sources: [fieldSet.contains(match.word) ? "field" : nil,
                                  windowWords.contains(match.word) ? "window" : nil,
                                  imageSet.contains(match.word) ? "image" : nil].compactMap { $0 },
                        sameLetters: match.sameLetters, heardIsOrdinary: Self.isOrdinary(match.heard),
                        confidence: Self.lowest(confidence, for: match.heard),
                        isDistinctive: distinctive.contains(match.word)))
                }
            }
            let spoken = " " + ScreenWords.words(text).joined(separator: " ").lowercased() + " "
            for pair in pairs.values where spoken.contains(" \(pair.heard.lowercased()) ") {
                notes.append(Note(kind: "pair", dictation: id, app: app, heard: pair.heard, word: pair.word,
                                  heardIsOrdinary: Self.isOrdinary(pair.heard),
                                  confidence: Self.lowest(confidence, for: pair.heard), days: pair.days.count))
            }
            waiting[id] = notes
            settleIfReady(id)
            // The watch is over within half a minute. If its end never came,
            // keep the notes rather than lose them.
            try? await Task.sleep(for: .seconds(60))
            if waiting[id] != nil {
                ended[id] = (nil, false)
                settleIfReady(id)
            }
        }
    }

    /// The watch on a dictation is over. `edits` is nil when the field couldn't
    /// be read, so "left alone" is never claimed for text nobody looked at.
    func watchEnded(id: UUID, app: String?, edits: [CorrectionDiff.Change]?, settled: Bool) {
        guard Self.isActive else { return }
        ended[id] = (edits, settled)
        var other = 0
        for edit in edits ?? [] {
            guard Self.isWorthNoting(edit.corrected) else { other += 1; continue }
            write(Note(kind: "edit", dictation: id, app: app, heard: edit.heard, word: edit.corrected,
                       heardIsOrdinary: Self.isOrdinary(edit.heard),
                       looksLikeCorrection: CorrectionDiff.looksLikeCorrection(edit), settled: settled))
            if settled { remember(edit, on: Date()) }
        }
        // Ordinary rewording: counted, but the words aren't kept.
        if other > 0 { write(Note(kind: "edit", dictation: id, app: app, otherEdits: other)) }
        settleIfReady(id)
    }

    private func settleIfReady(_ id: UUID) {
        guard let notes = waiting[id], let end = ended[id] else { return }
        waiting[id] = nil
        ended[id] = nil
        for var note in notes {
            if note.kind != "window", let heard = note.heard, let word = note.word {
                note.outcome = Self.outcome(heard: heard, word: word, edits: end.edits)
            }
            write(note)
        }
    }

    private static func outcome(heard: String, word: String, edits: [CorrectionDiff.Change]?) -> String {
        guard let edits else { return "unseen" }
        let made = " \(word.lowercased()) ", was = " \(heard.lowercased()) "
        if edits.contains(where: { " \($0.corrected.lowercased()) ".contains(made) }) { return "made" }
        return edits.contains(where: { " \($0.heard.lowercased()) ".contains(was) }) ? "changed" : "left"
    }

    /// A correction worth learning brings in a word that isn't everyday, or a
    /// capital. "good" to "great" is only a change of mind.
    private static func isWorthNoting(_ corrected: String) -> Bool {
        corrected != corrected.lowercased() || !isOrdinary(corrected)
    }

    /// nil when formatting changed the words, so the speech model never scored them.
    private static func lowest(_ confidence: [String: Float], for heard: String) -> Float? {
        ScreenWords.words(heard).compactMap { confidence[$0.lowercased().filter(\.isLetter)] }.min()
    }

    // MARK: - System dictionary

    static func isOrdinary(_ text: String) -> Bool {
        let words = ScreenWords.words(text).map { $0.lowercased() }
        return !words.isEmpty && ordinary(words).isSuperset(of: words)
    }

    /// Which of these words the Mac's English dictionary knows. For a few
    /// words only: it waits on another process (0.3 s for 1,500 words).
    static func ordinary(_ words: [String]) -> Set<String> {
        let text = words.joined(separator: "\n")
        guard !text.isEmpty else { return [] }
        let unknown = NSSpellChecker.shared.check(
            text, range: NSRange(location: 0, length: (text as NSString).length),
            types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: english,
            inSpellDocumentWithTag: 0, orthography: nil, wordCount: nil)
        return known(words, in: text, unknown: unknown)
    }

    /// The same for a window's worth of words, without holding up the main actor.
    static func ordinaryInBackground(_ words: [String]) async -> Set<String> {
        let text = words.joined(separator: "\n")
        guard !text.isEmpty else { return [] }
        return await withCheckedContinuation { done in
            NSSpellChecker.shared.requestChecking(
                of: text, range: NSRange(location: 0, length: (text as NSString).length),
                types: NSTextCheckingResult.CheckingType.spelling.rawValue, options: english,
                inSpellDocumentWithTag: 0
            ) { @Sendable _, unknown, _, _ in
                done.resume(returning: known(words, in: text, unknown: unknown))
            }
        }
    }

    private static var english: [NSSpellChecker.OptionKey: Any] {
        [.orthography: NSOrthography.defaultOrthography(forLanguage: "en")]
    }

    private nonisolated static func known(_ words: [String], in text: String,
                                          unknown: [NSTextCheckingResult]) -> Set<String> {
        let whole = text as NSString
        return Set(words).subtracting(unknown.map { whole.substring(with: $0.range) })
    }

    // MARK: - The file

    private static let url = AppSupportPaths.dictator.appendingPathComponent("word-trial.jsonl")

    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func remember(_ edit: CorrectionDiff.Change, on date: Date) {
        let key = "\(edit.heard.lowercased())>\(edit.corrected)"
        pairs[key, default: (edit.heard, edit.corrected, [])].days.insert(Self.day.string(from: date))
    }

    private func loadPairs() -> [String: (heard: String, word: String, days: Set<String>)] {
        var out: [String: (heard: String, word: String, days: Set<String>)] = [:]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        for line in (try? String(contentsOf: Self.url, encoding: .utf8))?.split(separator: "\n") ?? [] {
            guard let note = try? decoder.decode(Note.self, from: Data(line.utf8)), note.kind == "edit",
                  note.settled == true, let heard = note.heard, let word = note.word else { continue }
            out["\(heard.lowercased())>\(word)", default: (heard, word, [])].days.insert(Self.day.string(from: note.date))
        }
        return out
    }

    private func write(_ note: Note) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard var line = try? encoder.encode(note) else { return }
        line.append(0x0A)
        let fm = FileManager.default
        if !fm.fileExists(atPath: Self.url.path) {
            fm.createFile(atPath: Self.url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: Self.url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }
}
