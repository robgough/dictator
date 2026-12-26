import ApplicationServices
import Foundation

/// Reads the text of the window being dictated into, beyond the focused field:
/// the messages above a reply box, the document beside a comment. Used for
/// spellings only and never stored.
///
/// Works outwards from the focused element, so when a limit bites, what's kept
/// is the text nearest the cursor. The limits are on the whole walk, not each
/// call: 0.25 s a call across hundreds of elements would be no limit at all.
/// Call it off the main actor.
enum AXWindowReader {
    struct Reading: Sendable {
        var text = ""
        var elements = 0
        var seconds = 0.0
        /// "done", "time", "elements", "characters", or why nothing was read.
        var stopped = "done"
    }

    static let maxSeconds = 0.8
    static let maxElements = 1_500
    static let maxCharacters = 16_000
    /// One long document shouldn't use up the whole allowance.
    private static let maxCharactersPerElement = 4_000

    /// Controls and chrome: their labels aren't the user's vocabulary.
    private static let skippedRoles: Set<String> = [
        "AXMenuBar", "AXMenu", "AXMenuItem", "AXMenuButton", "AXToolbar", "AXButton", "AXCheckBox",
        "AXRadioButton", "AXPopUpButton", "AXScrollBar", "AXSlider", "AXIncrementor", "AXImage",
        "AXProgressIndicator", "AXBusyIndicator", "AXSplitter", "AXTabGroup",
    ]

    private static let attributes: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute,
        kAXDescriptionAttribute, kAXChildrenAttribute,
    ]

    static func read(pid: pid_t) -> Reading {
        let started = CFAbsoluteTimeGetCurrent()
        // Timed out here: a `defer` in `scan` runs after its result is copied out.
        var reading = scan(pid: pid, started: started)
        reading.seconds = CFAbsoluteTimeGetCurrent() - started
        return reading
    }

    private static func scan(pid: pid_t, started: CFAbsoluteTime) -> Reading {
        var reading = Reading()
        guard AXIsProcessTrusted() else { reading.stopped = "no permission"; return reading }

        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let window = element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) else {
            reading.stopped = "no window"
            return reading
        }
        // On a locked screen apps answer with themselves instead of a window.
        guard role(of: window) == kAXWindowRole else { reading.stopped = "no window"; return reading }

        var seen = Set<AXUIElement>()
        var lines = Set<String>()

        /// Breadth-first through one subtree. False once a limit is reached.
        func walk(_ root: AXUIElement) -> Bool {
            var queue = [root]
            var next = 0
            while next < queue.count {
                let current = queue[next]
                next += 1
                guard seen.insert(current).inserted else { continue }
                if CFAbsoluteTimeGetCurrent() - started > maxSeconds { reading.stopped = "time"; return false }
                if reading.elements >= maxElements { reading.stopped = "elements"; return false }
                reading.elements += 1

                AXUIElementSetMessagingTimeout(current, 0.1)
                var raw: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(current, attributes as CFArray, [], &raw) == .success,
                      let values = raw as? [AnyObject], values.count == 5 else { continue }
                let role = values[0] as? String ?? ""
                if values[1] as? String == kAXSecureTextFieldSubrole || skippedRoles.contains(role) { continue }

                let value = (values[2] as? String) ?? ""
                // Catalyst apps put a message's text in its description.
                let text = (value.isEmpty ? (values[3] as? String ?? "") : value)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                // Containers often repeat their children's text word for word.
                if text.count > 1, lines.insert(text).inserted {
                    reading.text += text.prefix(maxCharactersPerElement) + "\n"
                    if reading.text.count >= maxCharacters { reading.stopped = "characters"; return false }
                }
                if CFGetTypeID(values[4]) == CFArrayGetTypeID(), let children = values[4] as? [AXUIElement] {
                    queue.append(contentsOf: children)
                }
            }
            return true
        }

        var level = element(app, kAXFocusedUIElementAttribute)
        var depth = 0
        while let current = level, depth < 40 {
            guard walk(current) else { return reading }
            if CFEqual(current, window) { return reading }
            // Widen to the parent. What's been read is skipped, and the parent
            // itself is new, so only its other children cost anything.
            level = element(current, kAXParentAttribute)
            if let parent = level, role(of: parent) == kAXApplicationRole { break }
            depth += 1
        }
        _ = walk(window)
        return reading
    }

    private static func element(_ of: AXUIElement, _ attribute: String) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(of, attribute as CFString, &ref) == .success,
              let ref, CFGetTypeID(ref) == AXUIElementGetTypeID() else { return nil }
        return (ref as! AXUIElement)
    }

    private static func role(of element: AXUIElement) -> String? {
        var ref: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &ref)
        return ref as? String
    }
}
