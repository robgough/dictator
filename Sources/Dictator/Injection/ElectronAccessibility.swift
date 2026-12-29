import AppKit
import ApplicationServices

/// Electron apps (Slack, Discord, Signal, Claude, Cursor) keep what's on
/// screen from Accessibility until an assistive app asks, by setting
/// `AXManualAccessibility`. Then they name the focused box and give the text
/// around the cursor, as other apps do.
///
/// Switched on the first time Dictator is used in each one, not before,
/// because the app does more work from then on: no change to typing or to
/// Slack's memory when measured, about 40 ms more to redraw a list of 1,500
/// messages (`scratch/paste-target-check/electron-cost.py`). It takes about two
/// seconds, so a short first dictation goes without. Left on until the app
/// quits: VoiceOver sets the same switch, and may be relying on it.
@MainActor
enum ElectronAccessibility {
    private static var asked: Set<pid_t> = []

    static func wakeIfNeeded(_ app: NSRunningApplication?) {
        guard let app, AXIsProcessTrusted(), !asked.contains(app.processIdentifier), isElectron(app) else { return }
        let pid = app.processIdentifier
        // Forget apps that have quit; their ids get reused.
        asked = asked.filter { NSRunningApplication(processIdentifier: $0) != nil }
        asked.insert(pid)
        Task.detached(priority: .userInitiated) { set(true, pid: pid) }
    }

    private static func isElectron(_ app: NSRunningApplication) -> Bool {
        guard let bundle = app.bundleURL else { return false }
        return FileManager.default.fileExists(
            atPath: bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path)
    }

    /// Blocking Accessibility messaging; call it off the main actor.
    @discardableResult
    nonisolated static func set(_ on: Bool, pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        return AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString,
                                            on ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }
}
