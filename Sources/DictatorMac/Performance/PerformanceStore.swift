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
}

/// Model ids that aren't catalog ids.
enum PerformanceModel {
    /// Apple Foundation Models — the OS picks the model, so there's no id.
    static let apple = "apple"
    /// A dictation no LLM pass ran on.
    static let none = "none"
}

/// Real-world speed, per model, per Mac, in `<synced>/performance.json`.
///
/// Inert until `start(directory:)`. Only Dictator calls it: the engines that
/// record are shared with Dictator Meetings, which has its own preferences
/// domain and so its own device id — it would show up as a phantom second Mac.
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

    private let enabled = OSAllocatedUnfairLock(initialState: false)
    private let queue = DispatchQueue(label: "net.robgough.Dictator.performance", qos: .utility)

    // Queue-confined.
    private var fileURL: URL?
    private var deviceKey = ""
    private var info: PerformanceDeviceInfo?
    private var pending: [PerformanceSeriesKey: [PerformanceSample]] = [:]
    private var flushScheduled = false

    private init() {}

    var isEnabled: Bool { enabled.withLock { $0 } }

    /// Turn recording on and point it at the synced folder. Main actor because
    /// the device id is get-or-create in the same preferences key
    /// `UsageStatsStore` uses, and that store is main-actor too — doing both
    /// on main means a first launch can't mint two ids.
    @MainActor
    func start(directory: URL) {
        let defaults = AppDefaults.shared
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
            self.deviceKey = "\(id)|\(info.chip)|\(info.memoryGB)GB"
            self.fileURL = directory.appendingPathComponent(PerformanceFile.filename)
        }
    }

    /// The synced folder moved. Writes what's pending to the old folder, then
    /// carries the file across if the new folder doesn't already have one —
    /// `SyncedStorage.relocateContents` doesn't know about this file. An
    /// existing file in the new folder wins: it may hold other Macs' rows.
    @MainActor
    func setDirectory(_ directory: URL) {
        guard isEnabled else { return }
        queue.async {
            let url = directory.appendingPathComponent(PerformanceFile.filename)
            guard url != self.fileURL else { return }
            self.flushOnQueue()
            let fm = FileManager.default
            if let old = self.fileURL, fm.fileExists(atPath: old.path), !fm.fileExists(atPath: url.path) {
                try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
                try? fm.copyItem(at: old, to: url)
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

    /// Every device's figures, this Mac's unwritten samples included.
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
    /// This Mac, read from sysctl. Off the main thread: `Host.current()` can
    /// stall on a name lookup.
    static func current() -> PerformanceDeviceInfo {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        #if os(macOS)
        let name = Host.current().localizedName ?? "Mac"
        let platform = "macOS"
        #else
        let name = "iPhone"
        let platform = "iOS"
        #endif
        return PerformanceDeviceInfo(
            deviceName: name,
            platform: platform,
            chip: sysctlString("machdep.cpu.brand_string") ?? "",
            hardwareModel: sysctlString("hw.model") ?? "",
            memoryBytes: sysctlInt64("hw.memsize") ?? 0,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            appVersion: build.isEmpty ? version : "\(version) (\(build))"
        )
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
