import AppKit
import SwiftUI

/// The app that's frontmost right now, kept current from
/// `didActivateApplicationNotification` (cheap, and no polling). Only the
/// HUD's delivery badge reads it.
@MainActor @Observable
final class FrontmostAppWatcher {
    static let shared = FrontmostAppWatcher()

    private(set) var pid: pid_t? = NSWorkspace.shared.frontmostApplication?.processIdentifier
    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            MainActor.assumeIsolated { FrontmostAppWatcher.shared.pid = pid }
        }
    }
}

/// The icon of the app the text will land in, shown only once you've moved
/// to a different app mid-dictation: with "Paste into the app you started
/// in" on, the text goes back there, and the icon says so before it happens.
/// While you stay in that app it's hidden; the app in front is the answer
/// and an icon would be noise.
struct DeliveryTargetBadge: View {
    var size: CGFloat = 18

    @Environment(AppState.self) private var state
    private var frontmost: FrontmostAppWatcher { .shared }

    var body: some View {
        ZStack {
            if let app = target {
                Image(nsImage: app.icon ?? NSWorkspace.shared.icon(for: .application))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                    .help("Going to \(app.localizedName ?? "the app you started in")")
                    .accessibilityLabel("Going to \(app.localizedName ?? "the app you started in")")
                    .popIn()
                    .transition(.opacity)
                    .id(app.processIdentifier)
            }
        }
        .animation(.easeOut(duration: 0.2), value: target?.processIdentifier)
    }

    private var target: NSRunningApplication? {
        guard let app = state.pipeline.deliveryTarget, !app.isTerminated,
              let front = frontmost.pid, front != app.processIdentifier,
              front != ProcessInfo.processInfo.processIdentifier
        else { return nil }
        return app
    }
}
