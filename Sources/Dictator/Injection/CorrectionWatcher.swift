import Foundation
import AppKit
import ApplicationServices

/// Notices when you fix one of Dictator's words by hand, and offers the fix as
/// a dictionary rule.
///
/// The flow is deliberately passive and slow:
///
/// 1. A dictation lands. Shortly after, we snapshot the focused field's whole
///    value — the text we delivered plus whatever surrounds it.
/// 2. We re-read the same field each second for a short while, and keep the
///    last text that stood still.
/// 3. `CorrectionDiff` re-locates our text using the untouched text either
///    side of it and reports single-word substitutions inside it.
/// 4. Anything that looks like a mis-hearing rather than a rewording becomes a
///    *suggestion* in Settings → Dictionary. Nothing is ever applied
///    automatically.
///
/// Nothing is stored but the two words: not the field, not the surrounding
/// document, not the app's contents. Both snapshots live in memory for the
/// length of the wait and are dropped immediately afterwards.
///
/// Off unless `settings.learnFromCorrectionsEnabled` is on (or the word trial
/// is running, which only takes notes), and inert without
/// Accessibility — the same permission the paste itself needs.
@MainActor
final class CorrectionWatcher {
    static let shared = CorrectionWatcher()

    /// Whether corrections become suggestions (`learnFromCorrectionsEnabled`).
    /// Kept in step by the pipeline; the word trial watches without it.
    var learns = false

    /// How long to watch. Long enough that the user has finished the sentence
    /// and gone back to fix the name. Corrections made later are missed, which
    /// is fine — the next dictation with the same word will catch it.
    private static let watchTime: Duration = .seconds(25)
    private static let readInterval: Duration = .seconds(1)

    /// Delay before the first snapshot. `TextInjector` posts ⌘V on a 40 ms
    /// delay and apps take a beat to update their text storage; 600 ms clears
    /// both comfortably without the user having had time to type.
    private static let pasteSettleDelay: Duration = .milliseconds(600)

    /// Fields longer than this are skipped outright. A correction inside a
    /// 200 kB document is not worth two reads of it, and the anchor search
    /// would be doing string scans proportional to the whole thing.
    /// `nonisolated` so the detached AX reads below can see it.
    private nonisolated static let maxFieldChars = 40_000

    /// AXUIElement is a CFType the Accessibility API explicitly permits
    /// calling from any thread — the calls are Mach IPC, and `AXContextReader`
    /// relies on the same property. Swift 6 can't know that, so the handle
    /// crosses into the detached read task inside this box.
    private struct ElementBox: @unchecked Sendable {
        let element: AXUIElement
    }

    /// One dictation being watched. A class so `flush` can pick up whatever
    /// the running watch has seen so far.
    private final class Pending {
        let dictation: UUID
        let box: ElementBox
        let fieldAfterPaste: String
        let delivered: String
        let appBundleID: String?
        /// The newest text seen, and the newest seen twice running. A word
        /// still being typed is only ever the first of those.
        var latest: String
        var settled: String?

        init(dictation: UUID, box: ElementBox, field: String, delivered: String, appBundleID: String?) {
            self.dictation = dictation
            self.box = box
            self.fieldAfterPaste = field
            self.delivered = delivered
            self.appBundleID = appBundleID
            self.latest = field
        }

        /// False once our text has gone: sent, cleared or closed.
        func saw(_ value: String?) -> Bool {
            guard let value, CorrectionDiff.stillHolds(delivered, in: value) else { return false }
            if value == latest { settled = value }
            latest = value
            return true
        }
    }

    private var pending: Pending?
    private var task: Task<Void, Never>?

    private init() {}

    /// Start watching the focused field for hand-corrections to `delivered`.
    /// Safe to call on every dictation: a second call ends the previous watch
    /// after giving it a chance to report (see `flush`).
    ///
    /// The field is read once a second, for `watchTime` at most, and the watch
    /// ends early when the text is sent or the user moves to another app.
    /// Reading only at the end missed every correction in a message that was
    /// fixed and then sent.
    func watch(delivered: String, appBundleID: String?, dictation: UUID) {
        flush()
        let needle = delivered.trimmingCharacters(in: .whitespacesAndNewlines)
        // A one-word dictation gives the diff nothing to anchor on, and the
        // "did they change it" question collapses into "did they retype the
        // whole field".
        guard AXIsProcessTrusted(), CorrectionDiff.words(needle).count >= 2 else {
            WordTrial.shared.watchEnded(id: dictation, app: appBundleID, edits: nil, settled: false)
            return
        }

        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.pasteSettleDelay)
            let snapshot = Task.isCancelled ? nil : await Self.readFocusedField()
            // The paste didn't land where we think it did (focus moved, the
            // app rewrote the field): there's nothing to compare against.
            guard !Task.isCancelled, let self, let snapshot, snapshot.value.contains(needle) else {
                WordTrial.shared.watchEnded(id: dictation, app: appBundleID, edits: nil, settled: false)
                return
            }
            let watched = Pending(dictation: dictation, box: snapshot.box, field: snapshot.value,
                                  delivered: needle, appBundleID: appBundleID)
            self.pending = watched

            let deadline = ContinuousClock.now + Self.watchTime
            while ContinuousClock.now < deadline {
                try? await Task.sleep(for: Self.readInterval)
                guard !Task.isCancelled else { return }
                let value = await Self.readValue(watched.box)
                guard !Task.isCancelled else { return }
                guard watched.saw(value) else { break }
                if let appBundleID, NSWorkspace.shared.frontmostApplication?.bundleIdentifier != appBundleID { break }
            }
            guard self.pending === watched else { return }
            self.pending = nil
            self.evaluate(watched)
        }
    }

    /// End the outstanding watch now rather than waiting out the time. Called
    /// when the next dictation starts: dictate, fix, dictate again is the most
    /// common way corrections happen.
    func flush() {
        task?.cancel()
        task = nil
        // Take the outstanding watch synchronously rather than letting the
        // spawned task read `pending` later: `watch` calls `flush` before
        // arming a new one, and reading the field after that would evaluate
        // the *new* dictation against the *old* snapshot.
        guard let outstanding = pending else { return }
        pending = nil
        Task { @MainActor [weak self] in
            // They've gone back to talking, so the word they were fixing is
            // finished: this read counts as settled.
            let value = await Self.readValue(outstanding.box)
            if outstanding.saw(value) { outstanding.settled = outstanding.latest }
            self?.evaluate(outstanding)
        }
    }

    /// Drop any outstanding watch without reporting. Used when the feature is
    /// switched off mid-wait.
    func cancel() {
        task?.cancel()
        task = nil
        pending = nil
    }

    private func evaluate(_ pending: Pending) {
        let settled = pending.settled ?? pending.fieldAfterPaste
        if WordTrial.isActive {
            // Sent within a second of the last edit: worth noting, marked as
            // possibly half-typed.
            let isSettled = settled == pending.latest
            WordTrial.shared.watchEnded(
                id: pending.dictation, app: pending.appBundleID,
                edits: CorrectionDiff.phraseChanges(fieldAfterPaste: pending.fieldAfterPaste,
                                                    fieldNow: pending.latest, delivered: pending.delivered),
                settled: isSettled)
        }
        guard learns, settled != pending.fieldAfterPaste else { return }

        let changes = CorrectionDiff.changes(
            fieldAfterPaste: pending.fieldAfterPaste,
            fieldNow: settled,
            delivered: pending.delivered
        )
        let corrections = changes.filter(CorrectionDiff.looksLikeCorrection)
        guard !corrections.isEmpty else { return }
        for change in corrections {
            CorrectionSuggestionStore.shared.record(
                heard: change.heard,
                corrected: change.corrected,
                appBundleID: pending.appBundleID
            )
        }
        NSLog("[Dictator] Learned %d correction candidate(s) from a hand-edit.", corrections.count)
    }

    // MARK: - Accessibility reads

    private struct Snapshot {
        let box: ElementBox
        let value: String
    }

    /// The focused element and its whole text value. Detached so a busy app
    /// can't stall the main actor; the messaging timeout bounds the worst case
    /// the same way `AXContextReader` does.
    private static func readFocusedField() async -> Snapshot? {
        await Task.detached(priority: .utility) { () -> Snapshot? in
            let systemWide = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(systemWide, 0.25)
            var focusedRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
                  let focused = focusedRef else { return nil }
            let element = focused as! AXUIElement
            AXUIElementSetMessagingTimeout(element, 0.25)

            // Never read password fields, exactly as the context reader
            // refuses to.
            var subroleRef: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef)
            if (subroleRef as? String) == (kAXSecureTextFieldSubrole as String) { return nil }

            guard let value = Self.value(of: element) else { return nil }
            return Snapshot(box: ElementBox(element: element), value: value)
        }.value
    }

    private static func readValue(_ box: ElementBox) async -> String? {
        await Task.detached(priority: .utility) { () -> String? in
            AXUIElementSetMessagingTimeout(box.element, 0.25)
            return Self.value(of: box.element)
        }.value
    }

    private nonisolated static func value(of element: AXUIElement) -> String? {
        var valueRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef) == .success,
              let string = valueRef as? String,
              string.count <= maxFieldChars
        else { return nil }
        return string
    }
}
