import Foundation
import AppKit
import CoreGraphics
import ApplicationServices

enum DeliveryResult: Equatable, Sendable {
    case pasted
    case copiedOnly(reason: String)
}

@MainActor
final class TextInjector {
    /// Copies text to the pasteboard and synthesises ⌘V into the frontmost app.
    /// Returns whether the synthetic paste was actually attempted (it requires
    /// Accessibility permission). When permission is missing the previous
    /// clipboard is NOT restored, so the user can paste manually with ⌘V.
    ///
    /// When `selectAfterPaste` is true (assistant REPLACE), the focused
    /// element's selection range is captured before the paste and re-set
    /// afterwards to cover the just-inserted text — so the user can immediately
    /// reprompt or tweak what the assistant produced.
    @discardableResult
    func deliver(text: String, selectAfterPaste: Bool = false, pressReturnAfter: Bool = false) -> DeliveryResult {
        let pasteboard = NSPasteboard.general

        // Capture previous clipboard so we can restore it after a successful paste.
        let previous = pasteboard.pasteboardItems?.compactMap { item -> (NSPasteboard.PasteboardType, String)? in
            for type in item.types {
                if let value = item.string(forType: type) { return (type, value) }
            }
            return nil
        } ?? []

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        guard Self.hasAccessibilityPermission() else {
            // Trigger the one-shot system prompt so the user knows what to grant.
            Self.requestAccessibilityPrompt()
            return .copiedOnly(reason: "Accessibility permission required to paste. Text is on your clipboard — press ⌘V to paste.")
        }

        // Capture pre-paste selection up-front: the focused element and the
        // location of the existing selection/cursor. After the paste lands the
        // cursor sits at (location + pastedLength) and the selection is empty,
        // so we re-set it to (location, pastedLength) to cover the new text.
        let preSelection: PreSelection? = selectAfterPaste ? Self.capturePreSelection() : nil
        let pastedLength = text.utf16.count

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
            Self.synthesizeCommandV()
            if let pre = preSelection {
                // Small delay so the host app has processed the ⌘V and updated
                // its text storage before we set the selection range.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    Self.setSelectedRange(pre.element, location: pre.location, length: pastedLength)
                }
            }
            if pressReturnAfter {
                // 150 ms after the paste fires gives the host app time to
                // process ⌘V and update its text storage / send-on-Return
                // state. Shorter than that and apps like Slack and Discord
                // occasionally swallow the Return (paste hasn't landed
                // yet, so Return is interpreted in a state where the
                // input field doesn't exist or is still empty).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    Self.synthesizeReturn()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                guard !previous.isEmpty else { return }
                pasteboard.clearContents()
                for (type, value) in previous {
                    pasteboard.setString(value, forType: type)
                }
            }
        }
        return .pasted
    }

    // MARK: - Handing focus back to an app

    /// The window that had focus in an app, read so a later paste can land
    /// back in the same window after the user has wandered off.
    /// `@unchecked Sendable` because AXUIElement is an immutable CF reference
    /// that's safe to pass between threads but isn't annotated as such.
    struct FocusSnapshot: @unchecked Sendable {
        let pid: pid_t
        let window: AXUIElement
    }

    /// Reads `pid`'s focused window. Blocking AX messaging with a short
    /// timeout — call it off the main actor.
    nonisolated static func captureFocus(pid: pid_t) -> FocusSnapshot? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID()
        else { return nil }
        return FocusSnapshot(pid: pid, window: windowRef as! AXUIElement)
    }

    /// Whether the focused element (system-wide) is a password field.
    nonisolated static func focusedElementIsSecure() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let systemWide = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(systemWide, 0.25)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef else { return false }
        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSubroleAttribute as CFString, &subroleRef)
        return (subroleRef as? String) == (kAXSecureTextFieldSubrole as String)
    }

    private static let activationTimeout = Duration.milliseconds(1200)

    /// Brings `app` to the front and waits until it genuinely is, so a ⌘V
    /// sent next lands there. Returns false if it never came forward.
    ///
    /// `activate()` is a request, not a fact — and since macOS 14 activation
    /// is cooperative, so a request from an app that isn't active itself (a
    /// dictation finishing while some third app is in front) can be declined.
    /// Setting the app's `AXFrontmost` is the Accessibility route to the same
    /// place, which a trusted process may take; both are tried. Polling beats
    /// a fixed sleep: a small app is forward in a frame or two.
    ///
    /// With `focus`, the window that was focused when it was captured is
    /// raised too, so an app with several windows takes the paste in the one
    /// the user started in. The *field* is deliberately not re-focused:
    /// setting `AXFocused` on an NSTextField selects all of its text, and the
    /// paste would then replace it. A raised window restores its own first
    /// responder, which is the field in every ordinary case.
    static func bringForward(_ app: NSRunningApplication, restoring focus: FocusSnapshot? = nil) async -> Bool {
        guard !app.isTerminated else { return false }
        let pid = app.processIdentifier
        let isFront = { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        if !isFront() {
            _ = app.activate()
            // Off-main: AX messaging blocks until the target answers.
            await Task.detached(priority: .userInitiated) {
                guard AXIsProcessTrusted() else { return }
                let axApp = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(axApp, 0.25)
                AXUIElementSetAttributeValue(axApp, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }.value
            let deadline = ContinuousClock.now + activationTimeout
            while !isFront() {
                guard ContinuousClock.now < deadline, !app.isTerminated else { return false }
                try? await Task.sleep(for: .milliseconds(40))
            }
        }
        if let focus, focus.pid == pid {
            let raised = await Task.detached(priority: .userInitiated) { () -> Bool in
                let window = focus.window
                let axApp = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(axApp, 0.25)
                AXUIElementSetMessagingTimeout(window, 0.25)
                var currentRef: CFTypeRef?
                AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &currentRef)
                if let current = currentRef, CFEqual(current, window) { return false }
                // A window closed since is just an error here; the app's
                // current key window takes the paste, as it would have anyway.
                guard AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success else { return false }
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                return true
            }.value
            if raised { try? await Task.sleep(for: .milliseconds(80)) }
        }
        return true
    }

    static func hasAccessibilityPermission() -> Bool {
        // Screenshot mode renders the granted state rather than asking (and
        // rather than showing a "grant permission" banner in a marketing shot).
        if ScreenshotMode.isActive { return true }
        return AXIsProcessTrusted()
    }

    /// Whether the system-wide focused UI element is an editable text input.
    /// Used by the assistant pipeline to decide whether a `MODE: REPLACE` reply
    /// should actually paste (text input focused) or fall back to DRAFT-style
    /// clipboard-only delivery (nothing useful to paste into — e.g. a browser
    /// viewing a page with no input focused).
    static func focusedElementIsEditableText() -> Bool {
        guard hasAccessibilityPermission() else { return false }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard err == .success, let focused = focusedRef else { return false }
        let element = focused as! AXUIElement

        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String

        let editableRoles: Set<String> = [
            kAXTextFieldRole as String,
            kAXTextAreaRole as String,
            kAXComboBoxRole as String,
        ]
        if let role, editableRoles.contains(role) { return true }

        // Some apps expose search fields / web inputs via a subrole rather than
        // a distinct role — fall through to the subrole check before giving up.
        var subroleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subroleRef)
        if let subrole = subroleRef as? String {
            let editableSubroles: Set<String> = [
                kAXSearchFieldSubrole as String,
                kAXSecureTextFieldSubrole as String,
            ]
            if editableSubroles.contains(subrole) { return true }
        }
        return false
    }

    /// Pre-paste capture of the focused text element and its current selection
    /// location. The location stays valid across the paste because synthetic
    /// ⌘V replaces the selection (or inserts at the cursor) without shifting
    /// the starting offset.
    private struct PreSelection {
        let element: AXUIElement
        let location: Int
    }

    private static func capturePreSelection() -> PreSelection? {
        guard hasAccessibilityPermission() else { return nil }
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        guard err == .success, let focused = focusedRef else { return nil }
        let element = focused as! AXUIElement

        var rangeRef: CFTypeRef?
        let r = AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef)
        guard r == .success, let rangeValue = rangeRef else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(rangeValue as! AXValue, .cfRange, &range) else { return nil }
        return PreSelection(element: element, location: range.location)
    }

    private static func setSelectedRange(_ element: AXUIElement, location: Int, length: Int) {
        var range = CFRange(location: location, length: length)
        guard let value = AXValueCreate(.cfRange, &range) else { return }
        _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value)
    }

    /// Asks macOS to register Dictator in the Accessibility list and pop the
    /// system permission dialog. Safe to call repeatedly — when the app is
    /// already trusted, it's a no-op; when it isn't, macOS adds the app to
    /// `System Settings → Privacy & Security → Accessibility` so the user has
    /// somewhere to enable it.
    ///
    /// Exposed publicly so the Settings UI can trigger registration without
    /// having to perform a (failing) AX call first.
    static func requestAccessibilityPrompt() {
        // `kAXTrustedCheckOptionPrompt` is a CFString global that Swift 6 treats as
        // non-Sendable. Its underlying value is documented as "AXTrustedCheckOptionPrompt".
        let opts: NSDictionary = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    private static func synthesizeCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 0x09 // ANSI 'V'

        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        down?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)

        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        up?.flags = .maskCommand
        up?.post(tap: .cghidEventTap)
    }

    /// Posts a bare Return key event. Used by the per-mode "press Return
    /// after pasting" toggle so dictation into chat apps / search fields
    /// auto-submits. No modifiers — `.maskCommand` is explicitly cleared
    /// so a held modifier from somewhere else can't promote this into
    /// ⌘↩ (which means very different things app-to-app).
    private static func synthesizeReturn() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let returnKey: CGKeyCode = 0x24 // ANSI Return

        let down = CGEvent(keyboardEventSource: source, virtualKey: returnKey, keyDown: true)
        down?.flags = []
        down?.post(tap: .cghidEventTap)

        let up = CGEvent(keyboardEventSource: source, virtualKey: returnKey, keyDown: false)
        up?.flags = []
        up?.post(tap: .cghidEventTap)
    }
}
