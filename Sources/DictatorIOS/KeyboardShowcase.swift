import SwiftUI

/// Keyboard mockup used only for App Store screenshots.
///
/// The real Dictator keyboard is an app-extension binary that only
/// shows up inside other apps after the user enables it in Settings →
/// Keyboards. We can't drive that automatically in the iOS Simulator
/// without a long setup dance (provision the extension, switch into
/// Notes, switch keyboards). So this puts a faux compose surface up top
/// and the keyboard's real layout, `KeyboardRootView` (compiled into the
/// app for this, see project.yml), at its real height below — the
/// screenshot can't drift from the keyboard because it is the keyboard.
///
/// Gated behind `DICTATOR_SCREENSHOT_STATE` (or the matching
/// `-DictatorScreenshotState_…` launch argument) so only the screenshot
/// harness ever surfaces it:
/// - `keyboard`: idle, with a Dictator transcript on the clipboard.
/// - `keyboard-recording`: a dictation in progress (the red pill).
/// - `keyboard-assist`: an Assist instruction in progress (the violet pill).
struct KeyboardShowcase: View {
    enum State: String, CaseIterable {
        case idle = "keyboard"
        case recording = "keyboard-recording"
        case assist = "keyboard-assist"
    }

    /// The showcase state the harness asked for, or nil to run the app.
    static var requested: State? {
        if let value = ProcessInfo.processInfo.environment["DICTATOR_SCREENSHOT_STATE"],
           let state = State(rawValue: value) {
            return state
        }
        let arguments = CommandLine.arguments
        return State.allCases.first { arguments.contains("-DictatorScreenshotState_\($0.rawValue)") }
    }

    var state: State = .idle

    var body: some View {
        VStack(spacing: 0) {
            // A message thread, which is where a phone keyboard gets used.
            // Plain bubbles, not a copy of any real app.
            header
            VStack(spacing: 8) {
                bubble("Are you two still all right for Saturday?", mine: false)
                bubble("Yes! I've booked the table for seven, there are six of us.", mine: true)
                bubble("Lovely. Is that the new place by the station?", mine: false)
                bubble("That's the one. Kayleigh says the pies are very good.", mine: true)
                bubble("Sold. Do you want a lift there?", mine: false)
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            Spacer(minLength: 8)
            composer
            keyboard
                .frame(height: KeyboardRootView.height)
                .background(Color(.secondarySystemBackground).ignoresSafeArea(edges: .bottom))
        }
        .background(Color(.systemBackground).ignoresSafeArea())
    }

    private var header: some View {
        VStack(spacing: 5) {
            Text("TW")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(Circle().fill(Color.teal))
            Text("Tina Wickens").font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        Text(text)
            .foregroundStyle(mine ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 19, style: .continuous)
                .fill(mine ? Color.accentColor : Color(.secondarySystemBackground)))
            .frame(maxWidth: 280, alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private var composer: some View {
        HStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 1).fill(.tint).frame(width: 2, height: 21)
            Spacer()
        }
        .padding(.horizontal, 15)
        .frame(height: 40)
        .overlay(Capsule().strokeBorder(Color(.separator)))
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var keyboard: some View {
        KeyboardRootView(
            onMicPress: {},
            onAssistPress: {},
            session: session,
            levels: Self.levels,
            notice: nil,
            onStop: {},
            onCancel: {},
            onEndSession: {},
            onUndo: {},
            onSpace: {},
            onReturn: {},
            assistSupported: true,
            canAssist: true,
            onBackspacePress: {},
            onBackspaceRelease: {},
            canUndo: false,
            canPaste: true,
            pastePreview: "Yes please, that would be great. Shall we say half six at ours?",
            onPaste: {}
        )
    }

    private var session: KeyboardBridge.SessionState? {
        switch state {
        case .idle:
            return nil
        case .recording, .assist:
            return KeyboardBridge.SessionState(
                phase: .recording,
                mode: state == .assist ? .assist : .record,
                serving: nil,
                level: 0.5,
                expiresAt: nil,
                updatedAt: Date()
            )
        }
    }

    /// A plausible stretch of speech for the meter.
    private static let levels = KeyboardLevels((0..<64).map { i in
        let x = Double(i)
        return Float(0.18 + 0.32 * abs(sin(x * 0.7)) * (0.6 + 0.4 * abs(cos(x * 0.23))))
    })
}
