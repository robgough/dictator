import AppKit
import SwiftUI

/// One-slot registry a Settings pane hands its `ScrollViewProxy` to, so the
/// screenshot runner can scroll a named section into frame once layout has
/// settled. Inert in a normal launch: `register` no-ops unless screenshot mode
/// is on, and nothing but `ScreenshotRunner` ever calls `scroll(to:)`.
@MainActor
enum ScreenshotScroll {
    private(set) static var proxy: ScrollViewProxy?

    static func register(_ proxy: ScrollViewProxy) {
        guard ScreenshotMode.isActive else { return }
        self.proxy = proxy
    }

    static func scroll(to id: String, anchor: UnitPoint = .top) {
        proxy?.scrollTo(id, anchor: anchor)
    }
}

/// Developer-only screenshot mode for the dictation app. See `ScreenshotMode`
/// (DictatorCore) for the environment contract, and `scripts/mac-screenshots.sh`
/// for the driver. Entered from `AppDelegate.applicationDidFinishLaunching`
/// *before* the single-instance guard and before `AppState.bootstrap()`, so the
/// capture process registers no hotkeys, starts no LLM socket, checks no
/// permissions, loads no models and never disturbs the user's running copy.
@MainActor
enum ScreenshotRunner {

    static func run() {
        ScreenshotWindowCapture.startWatchdog(seconds: ScreenshotMode.shot == "live-demo" ? 300 : 20)
        ScreenshotWindowCapture.forceLightAppearance()
        NSApp.setActivationPolicy(.regular)
        seedSettings()
        // Hop off `applicationDidFinishLaunching` before doing any of the
        // window work: AppKit only finishes activating the app once the launch
        // callback has returned, and an inactive app draws inactive chrome
        // (grey traffic lights, untinted switches) — not what a marketing
        // screenshot wants.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { perform() }
    }

    private static func perform() {
        // The stage app is the one in front, so don't activate.
        if ScreenshotMode.shot == "live-demo" { return runLiveDemo() }
        NSApp.activate(ignoringOtherApps: true)
        ScreenshotWindowCapture.settle(seconds: 0.4)

        switch ScreenshotMode.shot {
        case "modes":           captureSettings(tab: .modes)
        case "hud-styles":      captureHUDStyles()
        case "assistant-draft": captureAssistantDraft()
        case "demo-history":    captureDemoHistory()
        case "journal":         captureJournal()
        case "chat":            captureChat()
        case "scratchpad":      captureScratchpad()
        case "hud-film":        filmHUD()
        case "languages":       captureLanguagesOnboarding()
        case "languages-sheet": captureLanguagesSheet()
        case "models-step", "ready-step": captureModelsStep()
        case "models-rec":      captureModelsRecommendation()
        case "models-rerun":    captureModelsRerun()
        case "no-model":        captureNoModel()
        case "silent-mic":      captureSilentMic()
        default:
            NSLog("[Screenshot] Unknown shot '\(ScreenshotMode.shot ?? "")' for Dictator")
            exit(64)
        }
    }

    // MARK: - Fixture data (fictional; never the user's own)

    /// The fixtures live in `DemoFixtures`, shared with the user-facing Demo
    /// mode — one cast, one set of facts, so a marketing shot and a recorded
    /// demo can never drift apart.
    private static func seedSettings() {
        AppState.shared.settings = DemoFixtures.settings()
        AppState.shared.pipeline.settingsChanged(AppState.shared.settings)
    }

    /// A one-turn assistant thread whose reply is a short drafted email.
    private static func seedConversation() -> UUID {
        let thread = ChatThread.assistant(turns: [DemoFixtures.draftReplyTurn()])
        ChatStore.shared.upsert(thread)
        return thread.id
    }

    /// The dictation-history fixtures, written into this capture process's
    /// throwaway store (`DICTATOR_SCREENSHOT_DATA` rebases every path), oldest
    /// first so the store's newest-first ordering comes out right.
    private static func seedHistory() {
        for record in DemoFixtures.historyRecords().reversed() {
            DictationHistory.shared.append(record)
        }
    }

    /// The journal fixtures, written through `JournalWriter` into this capture
    /// process's throwaway synced folder so the window reads them the way it
    /// reads a real journal.
    private static func seedJournal() {
        AppState.shared.settings.journalPathTemplate = DemoFixtures.journalPathTemplate
        let settings = AppState.shared.settings
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        for entry in DemoFixtures.journalEntries {
            guard let day = calendar.date(byAdding: .day, value: -entry.daysAgo, to: today),
                  let date = calendar.date(
                      bySettingHour: entry.hour, minute: entry.minute, second: 0, of: day)
            else { continue }
            do {
                try JournalWriter.append(
                    text: entry.text,
                    pathTemplate: settings.journalPathTemplate,
                    headerTemplate: settings.journalHeaderTemplate,
                    entryTemplate: settings.journalEntryTemplate,
                    appName: nil,
                    date: date)
            } catch {
                fail("journal seed: \(error.localizedDescription)")
            }
        }
    }

    /// One chat: the journal read as a tool, a note saved from it, and the
    /// reply. The note is written to disk for real, because the file card
    /// re-reads it on every render.
    private static func seedChat() -> UUID {
        let modelID = "mlx-community/Qwen3.5-4B-4bit"
        AppState.shared.settings.llmEngine = .mlx
        AppState.shared.settings.llmModelID = modelID

        let start = Date().addingTimeInterval(-90)
        var thread = ChatThread(createdAt: start, modelID: modelID)
        thread.append(ChatMessage(kind: .user, text: DemoFixtures.chatUserMessage, timestamp: start))

        var search = ChatMessage(
            kind: .tool, text: "Read the journal", timestamp: start.addingTimeInterval(4),
            toolCall: ChatWireToolCall(
                name: "search_journal",
                arguments: .object(["query": .string("Laverick"), "days_back": .int(14)])))
        search.toolResult = DemoFixtures.chatJournalResult
        thread.append(search)

        guard let folder = try? ChatFiles.folder(for: thread) else { fail("no chat folder") }
        thread.filesFolderName = folder.folderName
        try? FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        let noteURL = folder.url.appendingPathComponent(DemoFixtures.chatNoteName)
        let noteData = Data(DemoFixtures.chatNote.utf8)
        do { try noteData.write(to: noteURL) } catch { fail("chat note: \(error.localizedDescription)") }

        var save = ChatMessage(
            kind: .tool, text: "Save a file", timestamp: start.addingTimeInterval(9),
            toolCall: ChatWireToolCall(
                name: "create_file",
                arguments: .object([
                    "name": .string(DemoFixtures.chatNoteName),
                    "contents": .string(DemoFixtures.chatNote),
                ])),
            producedFile: ProducedFile(
                name: DemoFixtures.chatNoteName, path: noteURL.path, byteCount: noteData.count))
        save.toolResult = "Saved \(DemoFixtures.chatNoteName)."
        thread.append(save)

        thread.append(ChatMessage(
            kind: .assistant, text: DemoFixtures.chatReply, timestamp: start.addingTimeInterval(14)))
        ChatStore.shared.upsert(thread)
        return thread.id
    }

    // MARK: - Shots

    private static func captureSettings(tab: DictationSubPane) {
        let controller = SettingsWindowController.shared
        controller.model.section = .dictation
        controller.model.dictationTab = tab
        controller.show()
        ScreenshotWindowCapture.settle(seconds: 1.2)
        guard let window = settingsWindow() else { fail("no settings window") }
        ScreenshotWindowCapture.place(window, size: NSSize(width: 940, height: 600))
        ScreenshotWindowCapture.settle(seconds: 1.0)
        write(window)
    }

    /// Settings -> Dictation -> History with the demo fixtures in it. Not used
    /// on the marketing site — it exists so the fixtures that back Demo mode
    /// can be eyeballed the same way every other shot is.
    private static func captureDemoHistory() {
        seedHistory()
        captureSettings(tab: .history)
    }

    private static func captureHUDStyles() {
        let controller = SettingsWindowController.shared
        controller.model.section = .general
        controller.show()
        ScreenshotWindowCapture.settle(seconds: 1.2)
        guard let window = settingsWindow() else { fail("no settings window") }
        // Tall enough that the pane runs from Permissions down to the HUD
        // gallery without scrolling: scrolled content slides under the
        // transparent toolbar and shows through as a ghost line in a capture,
        // and the Sounds cards below build their waveforms asynchronously.
        ScreenshotWindowCapture.place(window, size: NSSize(width: 940, height: 870))
        ScreenshotWindowCapture.settle(seconds: 1.5)
        write(window)
    }

    private static func captureAssistantDraft() {
        let id = seedConversation()
        let controller = AssistantResultController()
        controller.showThread(id: id, surface: true)
        ScreenshotWindowCapture.settle(seconds: 1.0)
        guard let window = ScreenshotWindowCapture.window(where: { $0.title == "Dictator Assistant" }) else {
            fail("no assistant window")
        }
        ScreenshotWindowCapture.place(window, size: NSSize(width: 780, height: 430))
        ScreenshotWindowCapture.settle(seconds: 1.0)
        write(window)
    }

    private static func captureJournal() {
        seedJournal()
        JournalWindowController.shared.show()
        // The journal loads its days in a `Task`, and main-actor tasks can't
        // run while we're still inside the main-queue block `run()` scheduled —
        // `settle()` spins the run loop, not the main queue. Return, and finish
        // from a timer, whose callback leaves the main queue free to drain.
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in
            MainActor.assumeIsolated { finishJournal() }
        }
    }

    private static func finishJournal() {
        ScreenshotWindowCapture.settle(seconds: 1.0)
        guard !JournalStore.shared.populatedKeys.isEmpty else { fail("journal loaded no days") }
        guard let window = ScreenshotWindowCapture.window(where: { $0.title == "Dictator Journal" }) else {
            fail("no journal window")
        }
        ScreenshotWindowCapture.place(window, size: NSSize(width: 940, height: 640))
        ScreenshotWindowCapture.settle(seconds: 1.0)
        write(window)
    }

    private static func captureChat() {
        let id = seedChat()
        let controller = ChatWindowController.shared
        controller.show()
        controller.select(threadID: id)
        ScreenshotWindowCapture.settle(seconds: 1.5)
        guard let window = ScreenshotWindowCapture.window(where: { $0.title == "Dictator Chat" }) else {
            fail("no chat window")
        }
        ScreenshotWindowCapture.place(window, size: NSSize(width: 940, height: 700))
        ScreenshotWindowCapture.settle(seconds: 1.0)
        write(window)
    }

    private static var scratchpadController: ScratchpadController?
    private static var scratchpadTimer: Timer?

    /// The Scratchpad over a staged desktop, with the pill listening. Both are
    /// glass, so this shot only means anything with a scene behind it.
    private static func captureScratchpad() {
        guard let scene = ScreenshotScene.current, let hudOrigin = scene.hudOrigin else { fail("scratchpad needs a scene") }
        let note = SyncedStorage.directory.appendingPathComponent(ScratchpadStore.filename)
        try? DemoFixtures.scratchpadNote.write(to: note, atomically: true, encoding: .utf8)
        let state = AppState.shared
        state.settings.realtimeInterimEnabled = true
        let pad = ScratchpadController()
        scratchpadController = pad
        filmHUDController = DictationHUDController(state: state)
        pad.show()
        let words = DemoFixtures.scratchpadDictation.split(separator: " ").map(String.init)
        var said = 0
        // Timers, so the main queue drains between steps (see `captureJournal`).
        scratchpadTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { _ in
            MainActor.assumeIsolated {
                said += 1
                // Then stop: each new state moves the HUD back to the bottom
                // of the real screen.
                if said <= words.count + 3 {
                    state.pipeline.screenshotSetState(.recording(
                        level: [0.35, 0.8, 0.55, 0.9][said % 4], kind: .dictation,
                        interim: words.prefix(said).joined(separator: " ")))
                }
                guard let panel = NSApp.windows.first(where: { $0 is ScratchpadPanel }),
                      let hud = NSApp.windows.first(where: { $0 is IslandPanel }) else { fail("no scratchpad or HUD") }
                // Once the pad has slid in; then a second or so to settle.
                if said == words.count + 6 {
                    ScreenshotWindowCapture.place(panel, size: panel.frame.size)
                    scene.position(hud, at: hudOrigin)
                } else if said == words.count + 16 {
                    scratchpadTimer?.invalidate()
                    write(panel)
                }
            }
        }
    }

    // MARK: - Plumbing

    /// The Settings window is AppKit-owned and its `NSWindow` is private to the
    /// controller, so find it by its split-view content.
    private static func settingsWindow() -> NSWindow? {
        ScreenshotWindowCapture.window { $0.contentViewController is NSSplitViewController }
    }

    private static func write(_ window: NSWindow) -> Never {
        ScreenshotWindowCapture.activate(window)
        ScreenshotWindowCapture.settle(seconds: 0.5)
        guard let path = ScreenshotMode.outputPath else { fail("DICTATOR_SCREENSHOT_OUT unset") }
        let size = ScreenshotWindowCapture.capture(window, to: path)
        ScreenshotWindowCapture.finish(size, path: path)
    }

    // MARK: - Language picker (developer checks, not marketing shots)

    /// The onboarding wizard on its Languages step, two languages chosen so
    /// the "Mostly in" picker shows.
    private static func captureLanguagesOnboarding() {
        AppState.shared.settings.dictationLanguages = [.english, .french]
        AppState.shared.settings.primaryDictationLanguage = .french
        AppState.shared.showOnboarding()
        ScreenshotWindowCapture.settle(seconds: 1.2)
        guard let window = ScreenshotWindowCapture.window(where: { $0.title == "Welcome to Dictator" })
        else { fail("no onboarding window") }
        write(window)
    }

    /// The grid Settings → General's language sheet scrolls, unscrolled in a
    /// window of its own (a sheet can't be captured apart from its parent),
    /// so every group shows at once. Norwegian is chosen on Parakeet, so the
    /// "not supported" group and the "Mostly in" picker show too.
    private static var languagesWindow: NSWindow?
    private static func captureLanguagesSheet() {
        AppState.shared.settings.dictationLanguages = [.english, .german, .norwegian]
        AppState.shared.settings.primaryDictationLanguage = .german
        // DICTATOR_SCREENSHOT_WHISPER=1 shows Whisper Turbo's longer list.
        if ProcessInfo.processInfo.environment["DICTATOR_SCREENSHOT_WHISPER"] == "1" {
            AppState.shared.settings.transcriptionEngine = .whisper
            AppState.shared.settings.whisperModelID = "openai_whisper-large-v3-v20240930_turbo"
            AppState.shared.settings.dictationLanguages = [.english, .japanese, .vietnamese]
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentViewController = NSHostingController(
            rootView: VStack(alignment: .leading, spacing: 16) {
                DictationLanguageGrid()
                PrimaryDictationLanguagePicker()
            }
            .padding(20).frame(width: 640)
            .environment(AppState.shared))
        window.center()
        window.makeKeyAndOrderFront(nil)
        languagesWindow = window
        ScreenshotWindowCapture.settle(seconds: 1.2)
        write(window)
    }

    /// `DICTATOR_SCREENSHOT_LANGS` ("de,en", first is primary) for the
    /// recommendation shots; German and English by default.
    private static func seedShotLanguages() {
        let codes = (ProcessInfo.processInfo.environment["DICTATOR_SCREENSHOT_LANGS"] ?? "de,en")
            .split(separator: ",").map(String.init)
        let languages = codes.compactMap(DictationLanguage.init(rawValue:))
        AppState.shared.settings.dictationLanguages = languages
        AppState.shared.settings.primaryDictationLanguage = languages.first
    }

    /// The onboarding Models step's recommendation for the seeded languages.
    private static func captureModelsStep() {
        seedShotLanguages()
        AppState.shared.settings.hasCompletedOnboarding = false
        AppState.shared.showOnboarding()
        ScreenshotWindowCapture.settle(seconds: 1.5)
        guard let window = ScreenshotWindowCapture.window(where: { $0.title == "Welcome to Dictator" })
        else { fail("no onboarding window") }
        write(window)
    }

    /// Setup re-run on a Mac that already works: the footer must say plain
    /// "Continue" and leave the models alone. The script clones the installed
    /// models into the sandbox for this one.
    private static func captureModelsRerun() {
        seedShotLanguages()
        let state = AppState.shared
        state.settings.transcriptionEngine = .parakeet
        state.settings.parakeetModelID = "parakeet-ultra"
        state.settings.llmEngine = .mlx
        state.settings.llmModelID = "mlx-community/gemma-4-E2B-it-qat-4bit"
        state.settings.hasCompletedOnboarding = true
        state.showOnboarding()
        ScreenshotWindowCapture.settle(seconds: 1.5)
        guard let window = ScreenshotWindowCapture.window(where: { $0.title == "Welcome to Dictator" })
        else { fail("no onboarding window") }
        write(window)
    }

    /// The real dictation, journal and assistant entry points with no models
    /// on disk: each must refuse with a message and download nothing. Writes
    /// the message in every HUD style beside the main output.
    private static func captureNoModel() {
        let state = AppState.shared
        state.settings.transcriptionEngine = .parakeet
        state.settings.parakeetModelID = "parakeet-ultra"
        state.settings.llmEngine = .mlx
        filmHUDController = DictationHUDController(state: state)
        let manager = ModelManager.shared
        let starts: [(String, () -> Void, () -> Void)] = [
            ("dictation", { state.pipeline.startRecording() }, { state.pipeline.finishRecording() }),
            ("journal", { state.pipeline.startJournal() }, { state.pipeline.finishJournal() }),
            ("assistant", { state.pipeline.startAssistant() }, { state.pipeline.finishAssistant() }),
        ]
        for (name, press, release) in starts {
            press()
            release()
            guard case .failed(let message) = state.pipeline.state else { fail("\(name) wasn't refused: \(state.pipeline.state)") }
            ScreenshotWindowCapture.settle(seconds: 0.3)
            guard manager.parakeetStates["parakeet-ultra"] == .notDownloaded,
                  manager.llmStates[state.settings.llmModelID] == .notDownloaded
            else { fail("\(name) started a download") }
            guard settingsWindow() != nil else { fail("\(name) didn't open Settings") }
            NSLog("[Screenshot] \(name) refused: \(message)")
        }
        guard let out = ScreenshotMode.outputPath else { fail("DICTATOR_SCREENSHOT_OUT unset") }
        // Async, not `settle`: the HUD follows state through main-actor tasks,
        // which can't run while this function holds the main actor.
        Task { @MainActor in
            for style in HUDStyle.allCases {
                state.settings.hudStyle = style
                try? await Task.sleep(for: .seconds(0.4))   // a new press replaces the last message
                state.pipeline.startRecording()
                try? await Task.sleep(for: .seconds(1))
                guard let panel = NSApp.windows.first(where: { $0 is IslandPanel }) else { fail("no HUD panel") }
                let path = out.replacingOccurrences(of: ".png", with: "-\(style.rawValue).png")
                if !ScreenshotWindowCapture.captureFrame(panel, to: path) { fail("couldn't capture \(style.rawValue)") }
            }
            guard let window = settingsWindow() else { fail("no settings window") }
            write(window)
        }
    }

    /// "No sound" in place of the meter, and the message after release, in
    /// every HUD style on one sheet. Drawn off screen, so nothing pops up and
    /// it works with the Mac locked; no microphone is opened.
    private static func captureSilentMic() {
        guard let out = ScreenshotMode.outputPath else { fail("DICTATOR_SCREENSHOT_OUT unset") }
        let state = AppState.shared
        var rows: [NSImage] = []
        for (style, preview) in HUDStyle.allCases.flatMap({ [($0, true), ($0, false)] }) {
            state.settings.hudStyle = style
            state.settings.realtimeInterimEnabled = preview
            for (new, silent) in [
                (PipelineState.recording(level: 0.3, kind: .dictation, interim: ""), false),
                (.recording(level: 0, kind: .dictation, interim: ""), true),
                (.failed("No sound from MacBook Pro Microphone. Is it muted?"), false),
                (.failed("No speech heard from MacBook Pro Microphone"), false),
            ] {
                state.pipeline.screenshotSetSilentMic(silent ? "MacBook Pro Microphone" : nil)
                state.pipeline.screenshotSetState(new)
                let view = Group {
                    switch style {
                    case .island: DictationIslandContent(showsPreview: false).frame(width: 440, height: 90)
                    case .islandSmall:
                        CompactHUDContent(style: style, hovering: false, showsPreview: false)
                            .padding(.horizontal, 18).padding(.vertical, 10).frame(width: 400, height: 44)
                    case .pill, .mini:
                        CompactHUDContent(style: style, hovering: false)
                            .padding(.horizontal, style == .mini ? 11 : 14).padding(.vertical, style == .mini ? 6 : 9)
                    }
                }
                .background(Color.black)
                .environment(state)
                .environment(\.colorScheme, .dark)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 2
                guard let image = renderer.nsImage else { fail("couldn't draw \(style.rawValue)") }
                rows.append(image)
            }
        }
        let sheet = ImageRenderer(content: VStack(alignment: .leading, spacing: 10) {
            ForEach(rows.indices, id: \.self) { Image(nsImage: rows[$0]) }
        }.padding(16).background(Color.gray))
        sheet.scale = 2
        guard let tiff = sheet.nsImage?.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
              (try? png.write(to: URL(fileURLWithPath: out))) != nil
        else { fail("couldn't write the sheet") }
        exit(0)
    }

    /// Settings → Models with a setup that differs from the recommendation
    /// (Parakeet v3 and Apple's model, for German and English by default).
    private static func captureModelsRecommendation() {
        seedShotLanguages()
        AppState.shared.settings.transcriptionEngine = .parakeet
        AppState.shared.settings.parakeetModelID = "parakeet-tdt-0.6b-v3"
        AppState.shared.settings.llmEngine = .apple
        AppState.shared.settings.dismissedSetupRecommendation = nil
        let controller = SettingsWindowController.shared
        controller.model.section = .models
        controller.model.modelsTab = .transcription
        controller.show()
        ScreenshotWindowCapture.settle(seconds: 1.2)
        guard let window = settingsWindow() else { fail("no settings window") }
        ScreenshotWindowCapture.place(window, size: NSSize(width: 940, height: 700))
        ScreenshotWindowCapture.settle(seconds: 1.0)
        write(window)
    }

    // MARK: - HUD film (developer tool, not a marketing shot)

    /// Keeps the HUD controller alive for the film.
    private static var filmHUDController: DictationHUDController?

    /// Runs the real HUD through a scripted dictation and writes the panel
    /// as composited, ~30 frames a second, to `<out dir>/frame-NNNN.png`, so
    /// layout and animation can be judged frame by frame. Style from
    /// `DICTATOR_HUD_STYLE` (island, islandSmall, pill, mini). The words are
    /// invented, never real dictation.
    private static func filmHUD() {
        let env = ProcessInfo.processInfo.environment
        guard let out = ScreenshotMode.outputPath else { fail("DICTATOR_SCREENSHOT_OUT unset") }
        let dir = (out as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let state = AppState.shared
        if let raw = env["DICTATOR_HUD_STYLE"], let style = HUDStyle(rawValue: raw) {
            state.settings.hudStyle = style
        }
        state.settings.realtimeInterimEnabled = true
        filmHUDController = DictationHUDController(state: state)
        let words = ("so I was thinking we could move the planning meeting to Thursday "
            + "afternoon and then send the notes round to everyone before the weekend "
            + "so nobody is caught out on Monday morning").split(separator: " ").map(String.init)
        // (seconds from start, state)
        var script: [(Double, PipelineState)] = [(0.0, .warmingUp(kind: .dictation)),
                                                 (0.5, .recording(level: 0.2, kind: .dictation, interim: ""))]
        var t = 1.2
        for n in 1...words.count {
            let level: Float = n % 3 == 0 ? 0.25 : 0.7
            script.append((t, .recording(level: level, kind: .dictation,
                                         interim: words[..<n].joined(separator: " "))))
            t += 0.16
        }
        script.append((t + 0.4, .transcribing))
        script.append((t + 1.4, .formatting))
        let finalText = words.joined(separator: " ") + "."
        script.append((t + 2.4, .done(text: finalText, pasted: true, note: nil)))
        let end = t + 4.0
        let start = Date()
        var frame = 0
        var next = 0
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { _ in
            MainActor.assumeIsolated {
                let elapsed = Date().timeIntervalSince(start)
                while next < script.count, script[next].0 <= elapsed {
                    state.pipeline.screenshotSetState(script[next].1)
                    next += 1
                }
                if let panel = NSApp.windows.first(where: { $0 is IslandPanel }) {
                    let path = (dir as NSString).appendingPathComponent(String(format: "frame-%04d.png", frame))
                    if ScreenshotWindowCapture.captureFrame(panel, to: path) { frame += 1 }
                }
                if elapsed > end {
                    NSLog("[Screenshot] Filmed \(frame) frames into \(dir)")
                    exit(frame > 0 ? 0 : 1)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: - Homepage video (scripts/demo-video.sh)

    /// The real app for the homepage video: real microphone, models, HUD and
    /// paste, on a throwaway data folder. The stage app
    /// (`scripts/demo-film/Stage.swift`) presses the keys by posting commands,
    /// and hears each pipeline state back, so nothing here is scripted text.
    /// `DICTATOR_FILM_MIC` picks the microphone by name, `DICTATOR_HUD_STYLE`
    /// the HUD.
    private static func runLiveDemo() {
        NSApp.setActivationPolicy(.accessory)
        let env = ProcessInfo.processInfo.environment
        let state = AppState.shared
        state.settings.playSounds = false
        state.settings.visionContextEnabled = false
        state.settings.assistantMemoryEnabled = false
        state.settings.realtimeInterimEnabled = true
        state.settings.transcriptionEngine = .parakeet
        state.settings.parakeetModelID = "parakeet-ultra"
        state.settings.llmEngine = .mlx
        state.settings.userName = "Charlie"  // the assistant signs off emails with it
        state.settings.llmModelID = env["DICTATOR_FILM_LLM"] ?? "mlx-community/gemma-4-E2B-it-qat-4bit"
        if env["DICTATOR_FILM_POLISHED"] != nil { state.settings.defaultModeID = DictationMode.polishedID }
        if let raw = env["DICTATOR_HUD_STYLE"], let style = HUDStyle(rawValue: raw) { state.settings.hudStyle = style }
        state.pipeline.settingsChanged(state.settings)

        // Before the device manager is first touched: it reads this on init.
        if let name = env["DICTATOR_FILM_MIC"],
           let mic = AudioDeviceEnumerator.listInputDevices().first(where: { $0.name == name }),
           let data = try? JSONEncoder().encode([AudioDevice(uid: mic.uid, name: mic.name, manufacturer: mic.manufacturer)]) {
            AppDefaults.shared.set(data, forKey: "AudioDeviceManager.knownDevices.v1")
        }
        AudioDeviceManager.shared.bootstrap()
        ModelManager.shared.refreshCachedStates()
        filmHUDController = DictationHUDController(state: state)

        let filmInjector = TextInjector()
        let center = DistributedNotificationCenter.default()
        func tell(_ message: String) {
            center.postNotificationName(.init("net.robgough.Dictator.film.state"), object: message,
                                        userInfo: nil, deliverImmediately: true)
        }
        center.addObserver(forName: .init("net.robgough.Dictator.film.command"), object: nil, queue: .main) { note in
            let command = note.object as? String
            MainActor.assumeIsolated {
                switch command {
                case "dictate-down": state.pipeline.startRecording()
                case "dictate-up": state.pipeline.finishRecording()
                case "assist-down": state.pipeline.startAssistant()
                case "assist-up": state.pipeline.finishAssistant()
                case "replace":  // the delivery half of Assistant Mode, for scratch/paste-target-check
                    Task { @MainActor in
                        let grabbed = (try? await SelectionGrabber.grab()) ?? nil
                        let target = await TextInjector.pasteTarget()
                        var landed = target == .editable
                        if target == .unsure, let grabbed {
                            landed = await filmInjector.deliverChecking(text: "REPLACED", over: grabbed)
                        } else if landed {
                            filmInjector.deliver(text: "REPLACED", selectAfterPaste: true)
                        }
                        tell("replaced|\(target)|landed \(landed)|picked up \(grabbed ?? "nothing")|\(TextInjector.focusedElementSummary())")
                    }
                case "warm":  // as if VoiceOver or a similar tool had woken the app's Accessibility
                    Task { @MainActor in
                        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier {
                            let app = AXUIElementCreateApplication(pid)
                            for name in ["AXManualAccessibility", "AXEnhancedUserInterface"] {
                                AXUIElementSetAttributeValue(app, name as CFString, kCFBooleanTrue)
                            }
                        }
                        for _ in 0..<8 { _ = await TextInjector.pasteTarget(); try? await Task.sleep(for: .milliseconds(500)) }
                        tell("warmed|\(TextInjector.focusedElementSummary())")
                    }
                case "wake":  // as pressing a hotkey does, then what the delivery-time read sees
                    Task { @MainActor in
                        ElectronAccessibility.wakeIfNeeded(NSWorkspace.shared.frontmostApplication)
                        try? await Task.sleep(for: .seconds(3))
                        let c = AXContextReader.captureDetailed(maxBefore: 256, maxAfter: 64, requireFieldAccurate: true)
                        tell("awake|before '\(c.context?.textBefore ?? "nil")' after '\(c.context?.textAfter ?? "nil")' hint removed \(c.placeholderChars) \(c.reason ?? "")")
                    }
                case "selection":
                    Task { @MainActor in tell("selection|\((try? await SelectionGrabber.grab()) ?? "nothing")") }
                case "quit": exit(0)
                case let c? where c.hasPrefix("electron "):  // "electron on|off <pid>", for scratch/paste-target-check
                    let parts = c.split(separator: " "), pid = pid_t(parts[2]) ?? 0
                    let ok = ElectronAccessibility.set(parts[1] == "on", pid: pid)
                    // How many things it now describes; counts only, nothing is read.
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(4))
                        let count = await Task.detached { () -> Int in
                            var queue = [AXUIElementCreateApplication(pid)], n = 0
                            while let e = queue.popLast(), n < 5000 {
                                n += 1
                                var v: CFTypeRef?
                                if AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v) == .success { queue += v as? [AXUIElement] ?? [] }
                            }
                            return n
                        }.value
                        tell("electron|set \(ok)|\(count) elements")
                    }
                default: break
                }
            }
        }
        var last = ""
        let poll = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now: String
                switch state.pipeline.state {
                case .idle: now = "idle"
                case .recording: now = "recording"
                case .done(let text, let pasted, let note): now = "done|\(pasted)|\(note ?? "")|\(text)"
                case .failed(let message): now = "failed|\(message)"
                default: now = "working"
                }
                if now != last { last = now; tell(now) }
            }
        }
        RunLoop.main.add(poll, forMode: .common)
        Task { @MainActor in
            do {
                try await ParakeetServiceHolder.shared.ensureLoaded(modelID: state.settings.parakeetModelID)
                try await MLXLLMServiceHolder.shared.ensureLoaded(modelID: state.settings.llmModelID)
            } catch { fail("live-demo models: \(error)") }
            NSLog("[Screenshot] live-demo ready, mic \(AudioDeviceManager.shared.activeInputDeviceName()), accessibility \(AXIsProcessTrusted())")
            tell("ready|\(AXIsProcessTrusted())|\(AudioDeviceManager.shared.activeInputDeviceName())")
        }
    }

    private static func fail(_ reason: String) -> Never {
        NSLog("[Screenshot] \(reason)")
        exit(1)
    }
}
