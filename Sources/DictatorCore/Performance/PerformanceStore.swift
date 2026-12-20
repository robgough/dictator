import Foundation
import os

/// What an LLM call was for, so one model's figures can be split by the job —
/// time to first token depends far more on the prompt than on the model.
///
/// Set by the *caller* with `PerformanceContext.$llmKind.withValue(…)`, read
/// by the engine where it records. A task-local rather than a parameter so the
/// `LLMEngine` protocol (and Dictator Meetings, which conforms to nothing new)
/// doesn't change shape for a measurement. It survives `LLMScheduler`: an
/// `.interactive` job runs inline and a `.background` one in a `Task {}`,
/// which inherits task-locals.
enum PerformanceContext {
    @TaskLocal static var llmKind: String?
}

/// Kinds the engines fall back to when nobody said. Pass kinds
/// (`format`, `polish`, `messages`, `custom`, `translate`) come from the
/// pipeline's `DictationPass.Kind` raw values.
enum PerformanceLLMKind {
    static let paragraphs = "paragraphs"
    static let assistant = "assistant"
    static let compaction = "compact"
    static let chat = "chat"
    static let vision = "vision"
    /// Served to Dictator Meetings over the LLM socket.
    static let meetings = "meetings"
    /// A pass nobody tagged.
    static let pass = "pass"
    /// A plain completion nobody tagged.
    static let complete = "complete"

    // Dictator Meetings. Recorded by Meetings itself for its in-process and
    // cloud providers, and by Dictator for the ones it serves over the LLM
    // socket (the request carries the kind; see `LLMWireRequest.kind`).
    /// A live-notes pass folding new transcript into the outline.
    static let notesLive = "notes-live"
    /// The live outline's correction pass (drop/edit lines).
    static let notesLiveFix = "notes-live-fix"
    /// The final notes in one pass.
    static let notesFinal = "notes-final"
    /// One window of a long meeting's map-reduce notes.
    static let notesWindow = "notes-window"
    /// Merging windows' notes, the intermediate rounds and the final reduce.
    static let notesMerge = "notes-merge"
    static let meetingType = "meeting-type"
    static let meetingTitle = "meeting-title"
    static let speakers = "speakers"
    /// Ticking the coach's checklist off during the call.
    static let coachChecklist = "coach-checklist"
    static let coachReport = "coach-report"
    /// The meeting window's assistant chat.
    static let meetingChat = "meeting-chat"

    /// The kinds the LLM socket accepts from a client. Anything else is filed
    /// as `meetings`: the string becomes a key in a synced file, so a client
    /// doesn't get to invent them.
    static let meetingKinds: Set<String> = [
        notesLive, notesLiveFix, notesFinal, notesWindow, notesMerge, meetingType,
        meetingTitle, speakers, coachChecklist, coachReport, meetingChat,
    ]

    // iOS.
    /// The Apple Intelligence tidy pass.
    static let tidy = "tidy"
}

/// Display names for kinds, shared by every app's performance view. A kind
/// this build doesn't know (another device, a newer build) is shown readable
/// rather than hidden.
enum PerformanceKindLabel {
    static func label(_ kind: String) -> String {
        switch kind {
        case "format": return "Clean"
        case "polish": return "Polish"
        case "messages": return "Messages"
        case "custom": return "Custom"
        case "translate": return "Translate"
        case PerformanceLLMKind.paragraphs: return "Paragraphs"
        case PerformanceLLMKind.assistant: return "Assistant"
        case PerformanceLLMKind.compaction: return "Compaction"
        case PerformanceLLMKind.chat: return "Chat round"
        case PerformanceLLMKind.vision: return "Screen reading"
        case PerformanceLLMKind.meetings: return "Meetings"
        case PerformanceLLMKind.pass: return "Other pass"
        case PerformanceLLMKind.complete: return "Other"
        case PerformanceLLMKind.notesLive: return "Live notes"
        case PerformanceLLMKind.notesLiveFix: return "Live notes fixes"
        case PerformanceLLMKind.notesFinal: return "Meeting notes"
        case PerformanceLLMKind.notesWindow: return "Notes, per window"
        case PerformanceLLMKind.notesMerge: return "Notes, merging"
        case PerformanceLLMKind.meetingType: return "Meeting type"
        case PerformanceLLMKind.meetingTitle: return "Meeting title"
        case PerformanceLLMKind.speakers: return "Speaker names"
        case PerformanceLLMKind.coachChecklist: return "Coach checklist"
        case PerformanceLLMKind.coachReport: return "Coach report"
        case PerformanceLLMKind.meetingChat: return "Meeting chat"
        case PerformanceLLMKind.tidy: return "Tidy"
        default:
            return kind.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    /// Meeting speech kinds and diarization tracks.
    static func meetingPhase(_ kind: String) -> String {
        switch kind {
        case "live": return "live"
        case "post": return "after the call"
        case "mic": return "your mic"
        case "system": return "the call"
        default: return kind
        }
    }
}

/// Model ids that aren't catalog ids.
enum PerformanceModel {
    /// Apple Foundation Models — the OS picks the model, so there's no id.
    static let apple = "apple"
    /// A dictation no LLM pass ran on.
    static let none = "none"

    /// A cloud model, `<service>:<model id>` — `openai:gpt-5`,
    /// `anthropic:claude-sonnet-5`. The service is a fixed word, never a base
    /// URL: a custom endpoint is `custom:<model>`.
    static func cloud(_ service: String, _ model: String) -> String { "\(service):\(model)" }

    /// The service part of a cloud id, or nil for a local model.
    static func cloudService(of id: String) -> String? {
        guard let colon = id.firstIndex(of: ":") else { return nil }
        let service = String(id[..<colon])
        return ["openai", "openrouter", "anthropic", "custom"].contains(service) ? service : nil
    }
}

/// Real-world speed, per model, per device, in `<synced>/performance.json`
/// (the app container, or the shared folder the user picked, on iOS).
///
/// Inert until `start(directory:)`. Dictator, Dictator Meetings and the iOS
/// app each start it. The two Mac apps write the **same row**: Meetings reads
/// the device id out of Dictator's preferences domain rather than its own, so
/// one Mac stays one Mac, and a per-Mac lock file (`lockFile`, in Application
/// Support, never the synced folder) serialises the read–merge–write so the
/// two processes can't lose each other's samples. A per-process sub-key would
/// not have been enough on its own: every write rewrites the whole file, so
/// two processes racing on *different* rows still drop whichever row the
/// second writer read stale.
///
/// **Never touches the file on the main thread.** The synced folder can be
/// iCloud-evicted, and reading a dataless file blocks until it downloads
/// (35 s, once, on Record Meeting). Recording is a hop onto a private serial
/// queue; writes are batched and debounced there; the Settings pane reads
/// through `snapshot()`, which suspends rather than blocks.
///
/// Rows are keyed `<device id>|<chip>|<RAM>`: the device id is the one
/// `stats.json` uses, and the hardware suffix means a Migration Assistant move
/// to a new Mac — which carries the id across in preferences — starts a fresh
/// row instead of pooling an M1's figures with an M5's.
final class PerformanceStore: @unchecked Sendable {
    static let shared = PerformanceStore()

    /// Same key as `UsageStatsStore.deviceIDKey` (private to DictatorCore).
    private static let deviceIDKey = "DictatorUsageStats.deviceID.v1"
    /// Seconds between a sample and the write that carries it. Long enough
    /// that a dictation's handful of LLM calls lands in one write.
    private static let flushDelay: TimeInterval = 8
    /// After a failed read, wait this long before trying the file again.
    private static let retryDelay: TimeInterval = 120
    /// How long a flush waits for the other app to finish its write before
    /// giving up and rescheduling. Never blocks for long: `snapshot()` shares
    /// the queue, and the holder may be stuck reading an evicted file.
    private static let lockWait: TimeInterval = 0.5
    private static let lockRetryDelay: TimeInterval = 3

    /// `~/Library/Application Support/Dictator/performance.lock` on a Mac,
    /// shared by both Mac apps. Per Mac on purpose: a lock in the synced folder
    /// would be synced, evicted, and meaningless to another machine. nil on
    /// iOS, where only the app process writes.
    static var defaultLockFile: URL? {
        #if os(macOS)
        return AppSupportPaths.dictator.appendingPathComponent("performance.lock")
        #else
        return nil
        #endif
    }

    private let enabled = OSAllocatedUnfairLock(initialState: false)
    private let queue = DispatchQueue(label: "net.robgough.Dictator.performance", qos: .utility)

    // Queue-confined.
    private var fileURL: URL?
    private var deviceKey = ""
    private var info: PerformanceDeviceInfo?
    private var pending: [PerformanceSeriesKey: [PerformanceSample]] = [:]
    private var flushScheduled = false
    private var lockURL: URL?
    private var lockFD: Int32 = -1

    private init() {}

    var isEnabled: Bool { enabled.withLock { $0 } }

    /// Turn recording on and point it at the synced folder. Main actor because
    /// the device id is get-or-create in the same preferences key
    /// `UsageStatsStore` uses, and that store is main-actor too — doing both
    /// on main means a first launch can't mint two ids.
    ///
    /// `deviceIDDefaults` is where the id lives: this app's own domain by
    /// default; Dictator Meetings passes Dictator's, so both apps file under
    /// one row. `lockFile` serialises writes between processes on one device.
    @MainActor
    func start(directory: URL, deviceIDDefaults: UserDefaults? = nil,
               lockFile: URL? = PerformanceStore.defaultLockFile) {
        let defaults = deviceIDDefaults ?? AppDefaults.shared
        let id: String
        if let stored = defaults.string(forKey: Self.deviceIDKey), !stored.isEmpty {
            id = stored
        } else {
            id = UUID().uuidString
            defaults.set(id, forKey: Self.deviceIDKey)
        }
        enabled.withLock { $0 = true }
        queue.async {
            let info = PerformanceDeviceInfo.current()
            self.info = info
            self.deviceKey = info.rowKey(deviceID: id)
            self.fileURL = directory.appendingPathComponent(PerformanceFile.filename)
            self.lockURL = lockFile
        }
    }

    /// The synced folder moved. Writes what's pending to the old folder, then
    /// carries the file across if the new folder doesn't already have one —
    /// `SyncedStorage.relocateContents` doesn't know about this file. An
    /// existing file in the new folder wins, since it may hold other devices'
    /// rows, but this device's own history is merged into it (skipping samples
    /// it already has, so connecting the same folder twice can't double them).
    /// That matters most on iOS, where connecting a shared folder that already
    /// holds the Mac's file would otherwise leave the phone's figures behind.
    @MainActor
    func setDirectory(_ directory: URL) {
        guard isEnabled else { return }
        queue.async {
            let url = directory.appendingPathComponent(PerformanceFile.filename)
            guard url != self.fileURL else { return }
            self.flushOnQueue()
            let fm = FileManager.default
            if let old = self.fileURL, fm.fileExists(atPath: old.path) {
                if !fm.fileExists(atPath: url.path) {
                    try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
                    try? fm.copyItem(at: old, to: url)
                } else {
                    self.adoptRow(from: old, into: url)
                }
            }
            self.fileURL = url
        }
    }

    /// Record one sample. Callable from anywhere; never blocks.
    func record(_ key: PerformanceSeriesKey, _ values: [String: Double]) {
        guard isEnabled, !key.model.isEmpty else { return }
        let sample = PerformanceSample(values: values)
        guard !sample.v.isEmpty else { return }
        queue.async {
            var series = PerformanceSeries(key: key, samples: self.pending[key] ?? [])
            series.append(contentsOf: [sample])  // ring-capped while pending, too
            self.pending[key] = series.samples
            self.scheduleFlush(after: Self.flushDelay)
        }
    }

    /// One LLM call, filed under the caller's `PerformanceContext.llmKind`.
    func recordLLM(model: String, defaultKind: String, _ values: [String: Double]) {
        record(PerformanceSeriesKey(category: PerformanceCategory.llm, model: model,
                                    kind: PerformanceContext.llmKind ?? defaultKind),
               values)
    }

    /// Write anything pending, waiting at most `timeout` for it. For quit:
    /// `applicationWillTerminate` returns straight into `exit()`, so an async
    /// write would never land — but an evicted file can take seconds to read,
    /// and quitting must not wait on iCloud. The write is atomic, so `exit()`
    /// arriving mid-flush can lose the samples but can't tear the file.
    func flushNow(timeout: TimeInterval = 1) {
        guard isEnabled else { return }
        let done = DispatchSemaphore(value: 0)
        queue.async {
            self.flushOnQueue()
            done.signal()
        }
        _ = done.wait(timeout: .now() + timeout)
    }

    /// Write anything pending soon, without waiting. For iOS going to the
    /// background, where the app may be suspended before the debounce fires.
    func flushSoon() {
        guard isEnabled else { return }
        queue.async { self.flushOnQueue() }
    }

    /// Every device's figures, this device's unwritten samples included.
    func snapshot() async -> PerformanceSnapshot {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.snapshotOnQueue())
            }
        }
    }

    // MARK: - Queue-confined

    private func scheduleFlush(after delay: TimeInterval) {
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + delay) {
            self.flushScheduled = false
            self.flushOnQueue()
        }
    }

    private enum Existing {
        case missing
        case data(Data)
        case unreadable
    }

    private func readExisting(_ url: URL) -> Existing {
        do {
            return .data(try Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return .missing
        } catch let error as NSError
            where error.domain == NSPOSIXErrorDomain && error.code == Int(ENOENT) {
            return .missing
        } catch {
            return .unreadable
        }
    }

    private func flushOnQueue() {
        guard !pending.isEmpty, let url = fileURL, let info else { return }
        let locked = withFileLock { writePending(to: url, info: info) }
        if !locked {
            // The other app is mid-write (or stuck on an evicted read). Keep
            // the samples and come back; never write without the lock.
            scheduleFlush(after: Self.lockRetryDelay)
        }
    }

    /// Runs `body` holding the cross-process lock. false when the lock is
    /// held elsewhere past `lockWait`. With no lock file configured (iOS), or
    /// one that can't be opened, runs unlocked — today's single-writer case.
    private func withFileLock(_ body: () -> Void) -> Bool {
        guard let lockURL else { body(); return true }
        if lockFD < 0 {
            try? FileManager.default.createDirectory(
                at: lockURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            lockFD = open(lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
            if lockFD < 0 {
                NSLog("[Dictator] performance.lock couldn't be opened (errno %d) — writing unlocked.", errno)
                self.lockURL = nil
                body()
                return true
            }
        }
        let deadline = Date().addingTimeInterval(Self.lockWait)
        while flock(lockFD, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR, Date() < deadline else { return false }
            usleep(10_000)
        }
        defer { flock(lockFD, LOCK_UN) }
        body()
        return true
    }

    /// Merges this device's row from `old` into the file at `url`.
    private func adoptRow(from old: URL, into url: URL) {
        guard let info, case .data(let oldData) = readExisting(old) else { return }
        let carried = PerformanceFile.series(of: deviceKey, in: oldData)
        guard !carried.isEmpty else { return }
        let locked = withFileLock {
            guard case .data(let existing) = readExisting(url),
                  let bytes = try? PerformanceFile.merged(
                    existing: existing, deviceKey: deviceKey, info: info, pending: carried,
                    now: Int(Date().timeIntervalSince1970), deduplicate: true)
            else { return }
            try? bytes.write(to: url, options: .atomic)
        }
        if !locked { NSLog("[Dictator] performance.json: couldn't carry this device's row across — lock busy.") }
    }

    private func writePending(to url: URL, info: PerformanceDeviceInfo) {
        let existing: Data?
        switch readExisting(url) {
        case .missing: existing = nil
        case .data(let data): existing = data
        case .unreadable:
            NSLog("[Dictator] performance.json couldn't be read — keeping samples, will retry.")
            scheduleFlush(after: Self.retryDelay)
            return
        }
        do {
            let bytes = try PerformanceFile.merged(
                existing: existing, deviceKey: deviceKey, info: info,
                pending: pending, now: Int(Date().timeIntervalSince1970))
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url, options: .atomic)
            pending = [:]
        } catch PerformanceFile.MergeError.unreadableExisting {
            // Not ours to clobber: a half-synced file, or someone's hand edit.
            NSLog("[Dictator] performance.json isn't valid JSON — left alone, will retry.")
            scheduleFlush(after: Self.retryDelay)
        } catch {
            NSLog("[Dictator] performance.json write failed: %@", error.localizedDescription)
            scheduleFlush(after: Self.retryDelay)
        }
    }

    private func snapshotOnQueue() -> PerformanceSnapshot {
        var devices: [String: PerformanceDeviceRecord] = [:]
        if let url = fileURL, case .data(let data) = readExisting(url) {
            devices = (try? PerformanceFile.devices(in: data)) ?? [:]
        }
        if !pending.isEmpty, let info {
            let now = Int(Date().timeIntervalSince1970)
            var mine = devices[deviceKey]
                ?? PerformanceDeviceRecord(info: info, firstSeen: now, lastUpdated: now, series: [])
            mine.append(pending, now: now)
            devices[deviceKey] = mine
        }
        return PerformanceSnapshot(devices: devices, thisDeviceKey: deviceKey)
    }
}

struct PerformanceSnapshot: Sendable {
    var devices: [String: PerformanceDeviceRecord]
    var thisDeviceKey: String

    static let empty = PerformanceSnapshot(devices: [:], thisDeviceKey: "")
}

extension PerformanceDeviceInfo {
    /// This device, read from sysctl. Off the main thread: `Host.current()`
    /// can stall on a name lookup.
    static func current() -> PerformanceDeviceInfo {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        let appVersion = build.isEmpty ? version : "\(version) (\(build))"
        #if os(macOS)
        return PerformanceDeviceInfo(
            deviceName: Host.current().localizedName ?? "Mac",
            platform: "macOS",
            chip: sysctlString("machdep.cpu.brand_string") ?? "",
            hardwareModel: sysctlString("hw.model") ?? "",
            memoryBytes: sysctlInt64("hw.memsize") ?? 0,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            appVersion: appVersion
        )
        #else
        // No chip name on iOS: the model identifier stands in for it. The
        // Simulator's `hw.machine` is the host's architecture, so it reports
        // the simulated model through the environment instead. The device
        // name is the model's, not `UIDevice.name` — that's "iPhone" without
        // an entitlement, and main-actor besides.
        let machine = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"]
            ?? sysctlString("hw.machine") ?? ""
        let generic = machine.hasPrefix("iPad") ? "iPad" : "iPhone"
        return PerformanceDeviceInfo(
            deviceName: PerformanceDeviceNames.readable(machine) ?? generic,
            platform: "iOS",
            chip: "",
            hardwareModel: machine,
            memoryBytes: Int64(clamping: ProcessInfo.processInfo.physicalMemory),
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            appVersion: appVersion
        )
        #endif
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let value = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            .trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }

    private static func sysctlInt64(_ name: String) -> Int64? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return value
    }
}

extension Duration {
    /// As a `Double` of seconds, for the performance samples.
    var inSeconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
