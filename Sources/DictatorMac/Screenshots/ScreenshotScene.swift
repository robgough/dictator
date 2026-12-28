import AppKit
import CoreGraphics

/// A staged desktop behind the app's real windows, for pictures that show what
/// the app is being used with. Developer-only, like the rest of screenshot mode.
///
/// `scripts/mac-screenshots.sh` renders the desktop (an email, a call, a
/// calendar) from `scripts/scenes/scenes.html` and passes it in:
///
///   - `DICTATOR_SCREENSHOT_BACKDROP=<png>`: the desktop, at 2x.
///   - `DICTATOR_SCREENSHOT_AT=x,y,w,h`: where the shot's window goes, in
///     points from the desktop's top left. Leave off w,h for the shot's own size.
///   - `DICTATOR_SCREENSHOT_HUD_AT=x,y`: the same for the HUD panel.
///
/// It's a real window under the app's own, not a picture added afterwards,
/// because the Scratchpad, the pill and the companion are glass: they take
/// their colour from what's behind them. The capture names its windows one by
/// one, so nothing else on the person's screen can get into it.
@MainActor
final class ScreenshotScene {
    /// Whether there's a scene, without opening its window: a window that's
    /// there before launch finishes stops SwiftUI opening the app's own.
    static var isRequested: Bool {
        ScreenshotMode.isActive && !(ProcessInfo.processInfo.environment["DICTATOR_SCREENSHOT_BACKDROP"] ?? "").isEmpty
    }

    static let current: ScreenshotScene? = {
        let env = ProcessInfo.processInfo.environment
        guard ScreenshotMode.isActive, let path = env["DICTATOR_SCREENSHOT_BACKDROP"], !path.isEmpty else { return nil }
        guard let scene = ScreenshotScene(path: path) else {
            NSLog("[Screenshot] Can't use backdrop \(path)")
            exit(1)
        }
        return scene
    }()

    private let backdrop: NSWindow
    let slot: NSRect
    let hudOrigin: NSPoint?

    private init?(path: String) {
        guard let image = NSImage(contentsOfFile: path), let rep = image.representations.first,
              let screen = NSScreen.main else { return nil }
        let size = NSSize(width: rep.pixelsWide / 2, height: rep.pixelsHigh / 2)
        let visible = screen.visibleFrame
        guard size.width <= visible.width, size.height <= visible.height else {
            NSLog("[Screenshot] The scene is bigger than the screen")
            return nil
        }
        image.size = size
        let origin = NSPoint(x: (visible.midX - size.width / 2).rounded(), y: (visible.midY - size.height / 2).rounded())
        backdrop = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: .borderless,
                            backing: .buffered, defer: false)
        backdrop.isReleasedWhenClosed = false
        backdrop.hasShadow = false
        let view = NSImageView(frame: NSRect(origin: .zero, size: size))
        view.image = image
        view.imageScaling = .scaleAxesIndependently
        backdrop.contentView = view

        func numbers(_ key: String) -> [CGFloat] {
            (ProcessInfo.processInfo.environment[key] ?? "").split(separator: ",").compactMap { Double($0).map { CGFloat($0) } }
        }
        let at = numbers("DICTATOR_SCREENSHOT_AT")
        slot = NSRect(x: at.count > 0 ? at[0] : 0, y: at.count > 1 ? at[1] : 0,
                      width: at.count > 3 ? at[2] : 0, height: at.count > 3 ? at[3] : 0)
        let hud = numbers("DICTATOR_SCREENSHOT_HUD_AT")
        hudOrigin = hud.count == 2 ? NSPoint(x: hud[0], y: hud[1]) : nil
        backdrop.orderFrontRegardless()
    }

    /// Put `window`'s top left at `origin`, measured from the desktop's.
    func position(_ window: NSWindow, at origin: NSPoint) {
        window.setFrameTopLeftPoint(NSPoint(x: backdrop.frame.minX + origin.x, y: backdrop.frame.maxY - origin.y))
    }

    private typealias CreateFromArray = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?

    /// The desktop and this app's visible windows, as they're layered on screen.
    func capture() -> CGImage? {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateFromArray.self)
        let mine = Set(NSApp.windows.filter { $0.isVisible && $0.alphaValue > 0 }.map(\.windowNumber))
        let onScreen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
        // Front to back, which is the order the call expects.
        let ids = onScreen.compactMap { $0[kCGWindowNumber as String] as? Int }.filter(mine.contains)
        guard ids.last == backdrop.windowNumber, ids.count > 1 else {
            NSLog("[Screenshot] Unexpected window order \(ids), backdrop \(backdrop.windowNumber)")
            return nil
        }
        // The array holds the ids themselves, not boxed numbers.
        var pointers = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        guard let list = CFArrayCreate(nil, &pointers, pointers.count, nil) else { return nil }
        let top = NSScreen.screens[0].frame.maxY
        let rect = CGRect(x: backdrop.frame.minX, y: top - backdrop.frame.maxY,
                          width: backdrop.frame.width, height: backdrop.frame.height)
        return create(rect, list, 1 << 3)?.takeRetainedValue()
    }
}
