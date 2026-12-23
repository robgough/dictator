import Foundation

/// The transcript of the dictation being worked on, kept on disk until it
/// reaches history.
///
/// History is written at delivery, so anything that killed the app during
/// formatting took the user's words with it. This is written the moment the
/// speech model returns, and removed once the dictation is in history or the
/// user cancels it. One still here at launch means the app died partway:
/// `recover` turns it into a history record.
///
/// Per-Mac on purpose. In the synced folder another Mac would find a dictation
/// that's still running here and "recover" it, and iCloud could stall a write
/// that sits between the user and their text.
struct UnfinishedDictation: Codable, Equatable {
    var id = UUID()
    var timestamp = Date()
    let raw: String
    let style: String
    let inputDevice: String
    let appBundleID: String?

    static let note = "Dictator closed before this was delivered"

    static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Dictator/unfinished-dictation.json")
    }

    func save(to url: URL = defaultURL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(self).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Never in the way of the dictation itself.
            NSLog("[Dictator] Couldn't save the transcript before formatting: %@", error.localizedDescription)
        }
    }

    static func clear(at url: URL = defaultURL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// The dictation the last run never delivered, as a history record.
    /// Leaves the file alone: the caller clears it once the record is stored.
    static func recover(from url: URL = defaultURL) -> DictationRecord? {
        guard let data = try? Data(contentsOf: url),
              let draft = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return DictationRecord(
            id: draft.id, timestamp: draft.timestamp, raw: draft.raw, style: draft.style,
            stages: nil, formatted: nil, dictionaryCorrected: nil, tidied: nil, restructured: nil,
            final: draft.raw, pasted: false, inputDevice: draft.inputDevice, note: note,
            appBundleID: draft.appBundleID, deliveredToJournal: nil, visionTermCount: nil, passOutcomes: nil
        )
    }
}
