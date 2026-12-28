// The stage for the homepage video: a clean full-screen backdrop, an email to
// dictate into and a caption showing which key is held. It plays the spoken
// lines, "presses" Dictator's keys and records. Run by scripts/demo-video.sh.
//
// The recorder can only see this app and the filming copy of Dictator, so
// nothing else on the screen can end up in the video.
import AppKit
import ScreenCaptureKit
import AVFoundation

let env = ProcessInfo.processInfo.environment
let out = URL(fileURLWithPath: env["STAGE_OUT"]!)
let dictatorPID = pid_t(env["STAGE_DICTATOR_PID"]!)!
let audio = URL(fileURLWithPath: env["STAGE_AUDIO"]!)
let speaker = env["STAGE_SPEAKER"] ?? ""
/// Points, 1:1 with the video at 2x. For the island HUDs the top edge is the
/// screen's; for the bottom ones the frame sits around where the HUD appears.
let bottomHUD = ["pill", "mini"].contains(env["STAGE_HUD"] ?? "")
// Top to bottom for the pill: 28, caption 46, 24, email 300, 36, the pill at
// its tallest (three lines, about 108), 48.
let frame = CGSize(width: 860, height: bottomHUD ? 720 : 640)
let mailHeight: CGFloat = bottomHUD ? 430 : 336
final class Key: NSWindow { override var canBecomeKey: Bool { true }; override var canBecomeMain: Bool { true } }
final class Flipped: NSView { override var isFlipped: Bool { true } }

@MainActor final class Stage: NSObject, NSApplicationDelegate, SCStreamDelegate {
    var backdrop: NSWindow!, mail: Key!, text: NSTextView!, screen: NSScreen!
    let keycap = NSTextField(labelWithString: "fn"), caption = NSTextField(labelWithString: ""), cap = NSView(), chip = NSView()
    var stream: SCStream?, recording: SCRecordingOutput?
    var state = "", waiters: [(String) -> Bool] = []
    let gradient = CAGradientLayer()
    /// The film's top edge, in points down from the top of the screen.
    var top: CGFloat = 0
    let bus = DistributedNotificationCenter.default()

    func applicationDidFinishLaunching(_ n: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 240) { print("STAGE timed out"); self.quit(2) }
        screen = NSScreen.screens.first!
        NSApp.appearance = NSAppearance(named: .aqua)
        build()
        bus.addObserver(forName: .init("net.robgough.Dictator.film.state"), object: nil, queue: .main) { note in
            let s = note.object as? String ?? ""
            MainActor.assumeIsolated { self.state = s; print("STAGE state", s) }
        }
        Task { do { try await self.perform(); self.quit(0) } catch { print("STAGE error", error); self.quit(1) } }
    }
    func quit(_ code: Int32) { send("quit"); fflush(stdout); exit(code) }
    func send(_ c: String) { bus.postNotificationName(.init("net.robgough.Dictator.film.command"), object: c, userInfo: nil, deliverImmediately: true) }

    func label(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ colour: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: s); l.font = .systemFont(ofSize: size, weight: weight); l.textColor = colour; l.sizeToFit(); return l
    }

    func build() {
        // Covers the whole screen, menu bar included, but sits below the HUD.
        backdrop = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let root = Flipped(frame: CGRect(origin: .zero, size: screen.frame.size)); root.wantsLayer = true
        let g = gradient; g.frame = CGRect(x: root.bounds.midX - frame.width / 2, y: 0, width: frame.width, height: frame.height)
        g.colors = [NSColor(srgbRed: 0.55, green: 0.63, blue: 0.93, alpha: 1), NSColor(srgbRed: 0.72, green: 0.66, blue: 0.93, alpha: 1), NSColor(srgbRed: 0.96, green: 0.78, blue: 0.76, alpha: 1)].map(\.cgColor)
        g.startPoint = .zero; g.endPoint = CGPoint(x: 1, y: 1)
        root.layer!.backgroundColor = NSColor(srgbRed: 0.6, green: 0.62, blue: 0.85, alpha: 1).cgColor
        root.layer!.addSublayer(g)
        backdrop.contentView = root; backdrop.level = .normal
        backdrop.setFrame(screen.frame, display: true)

        let left = root.bounds.midX - frame.width / 2
        chip.wantsLayer = true; chip.layer!.cornerRadius = 15; chip.layer!.backgroundColor = NSColor.white.withAlphaComponent(0.55).cgColor
        cap.wantsLayer = true; cap.layer!.cornerRadius = 7; cap.layer!.borderWidth = 1
        keycap.font = .systemFont(ofSize: 15, weight: .semibold); keycap.alignment = .center
        caption.font = .systemFont(ofSize: 16, weight: .medium); caption.textColor = NSColor(white: 0.13, alpha: 1)
        for v in [cap, caption] as [NSView] { chip.addSubview(v) }
        cap.addSubview(keycap); root.addSubview(chip)
        chip.frame.origin = CGPoint(x: left, y: frame.height - 72)

        // Borderless with a drawn title bar: macOS swaps a real window's
        // traffic lights for a "being shared" badge while it's recorded.
        mail = Key(contentRect: CGRect(x: 0, y: 0, width: 660, height: mailHeight), styleMask: .borderless, backing: .buffered, defer: false)
        mail.isOpaque = false; mail.backgroundColor = .clear; mail.hasShadow = true
        let shell = Flipped(frame: CGRect(x: 0, y: 0, width: 660, height: mailHeight)); shell.wantsLayer = true
        shell.layer!.backgroundColor = NSColor.white.cgColor; shell.layer!.cornerRadius = 14; shell.layer!.masksToBounds = true
        for (i, colour) in [NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1), NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1), NSColor(srgbRed: 0.16, green: 0.79, blue: 0.25, alpha: 1)].enumerated() {
            let dot = NSView(frame: CGRect(x: 16 + i * 22, y: 13, width: 13, height: 13)); dot.wantsLayer = true; dot.layer!.cornerRadius = 6.5; dot.layer!.backgroundColor = colour.cgColor; shell.addSubview(dot)
        }
        let title = label("New Message", 13, .semibold, NSColor(white: 0.25, alpha: 1)); title.setFrameOrigin(CGPoint(x: 330 - title.frame.width / 2, y: 11)); shell.addSubview(title)
        let c = Flipped(frame: CGRect(x: 0, y: 36, width: 660, height: mailHeight - 36)); shell.addSubview(c)
        for (i, row) in [("To:", "Joanna Henshaw"), ("Subject:", "Planning meeting")].enumerated() {
            let y = CGFloat(12 + i * 36)
            let a = label(row.0, 14, .regular, .secondaryLabelColor), b = label(row.1, 14, .regular, .labelColor)
            a.setFrameOrigin(CGPoint(x: 22, y: y)); b.setFrameOrigin(CGPoint(x: 26 + a.frame.width, y: y)); c.addSubview(a); c.addSubview(b)
            let line = NSView(frame: CGRect(x: 22, y: y + 27, width: 616, height: 1)); line.wantsLayer = true; line.layer!.backgroundColor = NSColor(white: 0.9, alpha: 1).cgColor; c.addSubview(line)
        }
        text = NSTextView(frame: CGRect(x: 16, y: 90, width: 628, height: mailHeight - 136))
        text.font = .systemFont(ofSize: 16); text.isRichText = false; text.drawsBackground = false
        text.isAutomaticSpellingCorrectionEnabled = false; text.isContinuousSpellCheckingEnabled = false; text.isGrammarCheckingEnabled = false
        text.isAutomaticTextCompletionEnabled = false; text.inlinePredictionType = .no
        let p = NSMutableParagraphStyle(); p.lineSpacing = 3; text.defaultParagraphStyle = p; text.typingAttributes = [.font: NSFont.systemFont(ofSize: 16), .paragraphStyle: p]
        c.addSubview(text); mail.contentView = shell
        // A real Edit menu, so ⌘V and ⌘C reach the text the way they would in any app.
        let bar = NSMenu(), appItem = NSMenuItem(), editItem = NSMenuItem(); appItem.submenu = NSMenu(); let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"); edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu = edit; bar.addItem(appItem); bar.addItem(editItem); NSApp.mainMenu = bar

        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        backdrop.orderFrontRegardless()
        if bottomHUD { top = screen.frame.height - frame.height - 80 }
        layout()
        mail.makeKeyAndOrderFront(nil); mail.makeFirstResponder(text)
        NSApp.activate(ignoringOtherApps: true)
        CGWarpMouseCursorPosition(CGPoint(x: screen.frame.midX, y: bottomHUD ? 40 : screen.frame.height - 40))
        show("fn", "Hold a key and talk", down: false)
    }

    func layout() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.frame.origin.y = top
        CATransaction.commit()
        mail.setFrameOrigin(CGPoint(x: screen.frame.midX - 330, y: screen.frame.maxY - top - (bottomHUD ? 98 : 190) - mail.frame.height))
    }

    /// Frames the film around the HUD's own window, wherever the Dock put it.
    func follow() {
        guard bottomHUD, let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
        let huds = all.filter { $0[kCGWindowOwnerPID as String] as? pid_t == dictatorPID }.compactMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary) }
        guard let hud = huds.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return }
        print("STAGE hud window", hud)
        // The canvas runs 20 below the shape, for its shadow (shadowBleed).
        top = min(hud.maxY - 20 + 48, screen.frame.height) - frame.height
        layout()
    }

    func show(_ key: String, _ words: String, down: Bool) {
        keycap.stringValue = key; caption.stringValue = words; keycap.sizeToFit(); caption.sizeToFit()
        let w = max(44, keycap.frame.width + 22)
        cap.frame = CGRect(x: 9, y: 8, width: w, height: 30); keycap.frame = CGRect(x: 0, y: 5, width: w, height: 20)
        cap.layer!.backgroundColor = (down ? NSColor(srgbRed: 0.29, green: 0.36, blue: 0.86, alpha: 1) : .white).cgColor
        cap.layer!.borderColor = NSColor(white: 0, alpha: 0.18).cgColor; keycap.textColor = down ? .white : NSColor(white: 0.13, alpha: 1)
        caption.setFrameOrigin(CGPoint(x: w + 20, y: 13))
        let total = w + 38 + caption.frame.width
        chip.frame = CGRect(x: chip.superview!.bounds.midX - total / 2, y: top + (bottomHUD ? 28 : frame.height - 74), width: total, height: 46)
    }

    func until(_ prefix: String, seconds: Double) async throws -> String {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if state.hasPrefix(prefix) { return state }
            if state.hasPrefix("failed") { throw NSError(domain: state, code: 1) }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw NSError(domain: "waited for \(prefix), got \(state)", code: 1)
    }
    func pause(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }
    func play(_ name: String) async throws {
        let p = AVPlayer(url: audio.appendingPathComponent(name)); if !speaker.isEmpty { p.audioOutputDeviceUniqueID = speaker }
        let d = try await p.currentItem!.asset.load(.duration).seconds
        p.play(); try await pause(d + 0.25); p.pause()
    }

    func startRecording() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let mine = ProcessInfo.processInfo.processIdentifier
        let apps = content.applications.filter { $0.processID == mine || $0.processID == dictatorPID }
        guard apps.count == 2 else { throw NSError(domain: "expected 2 apps to film, found \(apps.map(\.applicationName))", code: 1) }
        let id = screen.deviceDescription[.init("NSScreenNumber")] as! CGDirectDisplayID
        let filter = SCContentFilter(display: content.displays.first { $0.displayID == id }!, including: apps, exceptingWindows: [])
        let c = SCStreamConfiguration()
        c.sourceRect = CGRect(x: screen.frame.width / 2 - frame.width / 2, y: top, width: frame.width, height: frame.height)
        c.width = Int(frame.width * 2); c.height = Int(frame.height * 2); c.showsCursor = false
        c.minimumFrameInterval = CMTime(value: 1, timescale: 60); c.colorSpaceName = CGColorSpace.sRGB
        let s = SCStream(filter: filter, configuration: c, delegate: self)
        let r = SCRecordingOutputConfiguration(); r.outputURL = out; r.videoCodecType = .hevc; r.outputFileType = .mov
        let o = SCRecordingOutput(configuration: r, delegate: Sink.shared); try s.addRecordingOutput(o)
        try await s.startCapture(); stream = s; recording = o
    }

    func perform() async throws {
        let ready = try await until("ready", seconds: 90)
        guard ready.contains("|true|") else { throw NSError(domain: "Dictator copy has no Accessibility access: \(ready)", code: 1) }
        try await pause(1)
        // One of each off camera: a cold first pass takes seconds, and this is
        // what the app is like the rest of the day.
        show("fn", "Warming up", down: false)
        send("dictate-down"); _ = try await until("recording", seconds: 10); follow(); try await pause(0.3); try await play("dictate.wav")
        send("dictate-up"); _ = try await until("done", seconds: 60); _ = try await until("idle", seconds: 15)
        text.setSelectedRange(NSRange(location: 0, length: (text.string as NSString).length))
        send("assist-down"); _ = try await until("recording", seconds: 10); try await pause(0.3); try await play("assist.wav")
        send("assist-up"); _ = try await until("done", seconds: 60); _ = try await until("idle", seconds: 15)
        text.string = ""; print("STAGE ---- warm ----"); show("fn", "Hold a key and talk", down: false); try await pause(1)
        if env["STAGE_REHEARSE"] == nil { try await startRecording() }
        let t0 = Date(); func mark(_ s: String) { print(String(format: "STAGE %.2f %@", Date().timeIntervalSince(t0), s)) }
        try await pause(1.0)

        mark("dictate"); show("fn", "Hold and talk", down: true); send("dictate-down")
        _ = try await until("recording", seconds: 10); try await pause(0.35)
        try await play("dictate.wav"); try await pause(0.9)
        show("fn", "Let go", down: false); send("dictate-up"); mark("released")
        _ = try await until("done", seconds: 30); mark("done")
        show("fn", "Tidied up and typed in", down: false)
        try await pause(2); _ = try await until("idle", seconds: 15)

        text.setSelectedRange(NSRange(location: 0, length: (text.string as NSString).length))
        show("right ⌥", "Select text and say what to change", down: false); try await pause(1.5)
        mark("assist"); show("right ⌥", "Select text and say what to change", down: true); send("assist-down")
        _ = try await until("recording", seconds: 10); try await pause(0.35)
        // Hold on until the live text has caught up and can be read.
        try await play("assist.wav"); try await pause(2.0)
        show("right ⌥", "Let go", down: false); send("assist-up"); mark("released")
        let r = try await until("done", seconds: 40); mark("done " + r)
        if r.hasPrefix("done|false") {
            // An email is a draft: Dictator copies it and leaves the pasting to you.
            show("⌘V", "Ready to paste", down: false); try await pause(1.6)
            show("⌘V", "Ready to paste", down: true); text.paste(nil); mark("pasted"); try await pause(0.4)
            show("⌘V", "Done, all on your Mac", down: false)
        } else {
            show("right ⌥", "Done, all on your Mac", down: false)
        }
        try await pause(0.6); text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
        try await pause(5.5); mark("end")
        print("STAGE final text:\n\(text.string)")
        if let stream { try await stream.stopCapture(); try await pause(1.5) }
    }
}
final class Sink: NSObject, SCRecordingOutputDelegate {
    static let shared = Sink()
    func recordingOutput(_ o: SCRecordingOutput, didFailWithError e: any Error) { print("STAGE recording failed", e) }
}
setvbuf(stdout, nil, _IOLBF, 0)
let app = NSApplication.shared; app.setActivationPolicy(.regular)
let stage = MainActor.assumeIsolated { Stage() }; app.delegate = stage; app.run()
