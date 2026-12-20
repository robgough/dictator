import Foundation

// Foundation-only on purpose: `scratch/perf-store-check` symlinks this file and
// `PerformanceFileMerge.swift` to exercise the decode, ring, merge and
// percentile maths headlessly. Nothing in here may reach for AppKit, MLX or a
// main-actor singleton.

/// What a series measures. A `String`, not an enum, so a file written by a
/// newer build — with a category this one has never heard of — still decodes;
/// the UI shows the categories it knows and carries the rest through untouched.
enum PerformanceCategory {
    /// One speech-to-text call. Values: `audio`, `sec`.
    static let speech = "asr"
    /// A cold speech-model load. Values: `sec`.
    static let speechLoad = "asrLoad"
    /// One LLM call. Values: `sec`, and where the engine knows them `pt`, `ot`,
    /// `ttft`, `dec`, `pf` (MLX) or `pc`, `oc`, `ttft` (Apple).
    static let llm = "llm"
    /// A cold LLM load from disk. Values: `sec`.
    static let llmLoad = "llmLoad"
    /// Hotkey release to text delivered. Values: `sec`, `audio`, `words`, `cold`.
    static let dictation = "dictation"
    /// Dictator Meetings' speech-to-text: one sample per track after the call
    /// (`kind` `post`), and one per meeting summing its live chunks (`live`).
    /// Values: `audio`, `sec`. Its own category, not `asr`, because an hour of
    /// audio and a five-second dictation are different workloads.
    static let meetingSpeech = "meetingAsr"
    /// One diarization pass over one meeting track (`kind` is the track).
    /// Values: `audio`, `sec`.
    static let diarization = "diarization"
}

/// Short value keys, because three hundred samples per series in a synced file
/// add up. Spelled out here once so nobody has to guess what `ot` meant.
enum PerformanceValue {
    /// Wall-clock seconds for the whole thing being measured.
    static let seconds = "sec"
    /// Seconds of audio (after silence trimming).
    static let audioSeconds = "audio"
    /// Prompt tokens (exact, from MLX).
    static let promptTokens = "pt"
    /// Tokens prefilled this call, when a prompt cache made it fewer than `pt`.
    static let prefilledTokens = "pf"
    /// Output tokens (exact, from MLX).
    static let outputTokens = "ot"
    /// Seconds to the first output token: template + tokenisation + prefill.
    static let timeToFirstToken = "ttft"
    /// Seconds spent decoding after the first token (MLX's `generateTime`).
    static let decodeSeconds = "dec"
    /// Prompt and reply characters, for engines that don't report tokens.
    static let promptChars = "pc"
    static let outputChars = "oc"
    /// Words delivered by a dictation. A count, never the words.
    static let words = "words"
    /// 1 when a model had to be loaded during this dictation.
    static let coldLoad = "cold"
}

/// One measurement. A timestamp and a bag of numbers — no text, ever.
///
/// `v` is a dictionary rather than fixed fields so that adding a metric is not
/// a schema change, and so that a value an older build doesn't know about is
/// carried through its rewrite instead of dropped.
struct PerformanceSample: Equatable, Sendable {
    /// Seconds since 1970, whole seconds — sub-second timestamps buy nothing.
    var t: Int
    var v: [String: Double]

    init(t: Int, v: [String: Double]) {
        self.t = t
        self.v = v
    }

    init(date: Date = Date(), values: [String: Double]) {
        self.t = Int(date.timeIntervalSince1970)
        self.v = values.compactMapValues(Self.compact)
    }

    subscript(key: String) -> Double? { v[key] }

    /// Four decimal places at most, and nothing non-finite. JSONEncoder refuses
    /// NaN outright, so one bad division would otherwise fail the whole write.
    static func compact(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        return (value * 10_000).rounded() / 10_000
    }
}

extension PerformanceSample: Codable {
    private enum CodingKeys: String, CodingKey { case t, v }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        t = (try? c.decodeIfPresent(Int.self, forKey: .t)) ?? 0
        // Lossy per value: a string where a number should be costs that value,
        // not the sample.
        var values: [String: Double] = [:]
        if let raw = try? c.decodeIfPresent([String: LossyDouble].self, forKey: .v) {
            for (key, value) in raw { if let d = value.value { values[key] = d } }
        }
        v = values
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(t, forKey: .t)
        try c.encode(v, forKey: .v)
    }
}

/// Identity of a series. `model` is the thing being measured (an MLX repo id,
/// `apple`, a speech model id); `secondary` is the other model in a pairing —
/// the speech model under an end-to-end dictation; `kind` subdivides
/// (the pass, the speech engine, the dictation style).
struct PerformanceSeriesKey: Hashable, Sendable {
    var category: String
    var model: String
    var secondary: String
    var kind: String

    init(category: String, model: String, secondary: String = "", kind: String) {
        self.category = category
        self.model = model
        self.secondary = secondary
        self.kind = kind
    }
}

struct PerformanceSeries: Equatable, Sendable {
    var key: PerformanceSeriesKey
    /// Oldest first, at most `PerformanceSeries.capacity`.
    var samples: [PerformanceSample]

    /// Enough for a p90 to mean something, few enough that the figures follow a
    /// model or app update within a few days of normal use rather than averaging
    /// it against months of the old behaviour.
    static let capacity = 300

    /// Appends and keeps the ring in time order, so the trim drops the oldest
    /// samples even when two apps on one device flush interleaved batches (one
    /// app's pending samples can be older than what the other just wrote).
    mutating func append(contentsOf new: [PerformanceSample]) {
        let wasSortedUpTo = samples.last?.t ?? .min
        samples.append(contentsOf: new)
        if new.contains(where: { $0.t < wasSortedUpTo }) || !new.isSortedByTime {
            // Stable: equal timestamps keep their arrival order.
            samples = samples.enumerated()
                .sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }
                .map(\.element)
        }
        if samples.count > Self.capacity {
            samples.removeFirst(samples.count - Self.capacity)
        }
    }

    /// Appends only the samples not already present (same time and values).
    /// For carrying a row across folders, where the destination may already
    /// hold some of the same history from an earlier connect.
    mutating func appendDeduplicated(_ new: [PerformanceSample]) {
        var seen = Set(samples.map(SampleIdentity.init))
        let fresh = new.filter { seen.insert(SampleIdentity($0)).inserted }
        append(contentsOf: fresh)
    }

    private struct SampleIdentity: Hashable {
        var t: Int
        var v: [String: Double]
        init(_ sample: PerformanceSample) { t = sample.t; v = sample.v }
    }
}

private extension Array where Element == PerformanceSample {
    var isSortedByTime: Bool {
        zip(self, dropFirst()).allSatisfy { $0.t <= $1.t }
    }
}

extension PerformanceSeries: Codable {
    private enum CodingKeys: String, CodingKey {
        case category, model, secondary, kind, samples
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = PerformanceSeriesKey(
            category: (try? c.decodeIfPresent(String.self, forKey: .category)) ?? "",
            model: (try? c.decodeIfPresent(String.self, forKey: .model)) ?? "",
            secondary: (try? c.decodeIfPresent(String.self, forKey: .secondary)) ?? "",
            kind: (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        )
        samples = ((try? c.decodeIfPresent(LossyArray<PerformanceSample>.self, forKey: .samples))?
            .elements) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(key.category, forKey: .category)
        try c.encode(key.model, forKey: .model)
        if !key.secondary.isEmpty { try c.encode(key.secondary, forKey: .secondary) }
        try c.encode(key.kind, forKey: .kind)
        try c.encode(samples, forKey: .samples)
    }
}

/// What a device is, so figures from different hardware are never pooled.
struct PerformanceDeviceInfo: Equatable, Sendable {
    var deviceName: String
    var platform: String
    /// `machdep.cpu.brand_string`, e.g. "Apple M5 Pro".
    var chip: String
    /// `hw.model`, e.g. "Mac16,7" — tells two Macs with the same chip apart.
    var hardwareModel: String
    var memoryBytes: Int64
    var osVersion: String
    var appVersion: String

    var memoryGB: Int { Int((Double(memoryBytes) / 1_073_741_824).rounded()) }

    /// What the row key's hardware part is: the chip on a Mac, the raw model
    /// identifier ("iPhone17,1") on iOS, where sysctl has no chip name. Raw,
    /// never the readable name, so growing the name table can't fork a
    /// device into a second row.
    var keyHardware: String { chip.isEmpty ? hardwareModel : chip }

    /// `<device id>|<hardware>|<RAM>GB`.
    func rowKey(deviceID: String) -> String { "\(deviceID)|\(keyHardware)|\(memoryGB)GB" }

    var isMac: Bool { platform == "macOS" }

    /// "M5 Pro, 48 GB" — the "Apple" prefix is on every chip we run on. On iOS
    /// "iPhone 16 Pro, 8 GB" where the model identifier is one we know.
    var hardwareLabel: String {
        var chipLabel = chip
        if chipLabel.hasPrefix("Apple ") { chipLabel.removeFirst("Apple ".count) }
        if chipLabel.isEmpty {
            chipLabel = PerformanceDeviceNames.readable(hardwareModel)
                ?? (hardwareModel.isEmpty ? platform : hardwareModel)
        }
        return memoryBytes > 0 ? "\(chipLabel), \(memoryGB) GB" : chipLabel
    }
}

/// Readable names for the iPhone model identifiers `hw.machine` reports.
/// Display only — the identifier itself is what keys a row. Covers the
/// phones that can run Apple Intelligence plus the generation before;
/// anything else shows its identifier.
enum PerformanceDeviceNames {
    static func readable(_ identifier: String) -> String? { table[identifier] }

    private static let table: [String: String] = [
        "iPhone14,7": "iPhone 14", "iPhone14,8": "iPhone 14 Plus",
        "iPhone15,2": "iPhone 14 Pro", "iPhone15,3": "iPhone 14 Pro Max",
        "iPhone15,4": "iPhone 15", "iPhone15,5": "iPhone 15 Plus",
        "iPhone16,1": "iPhone 15 Pro", "iPhone16,2": "iPhone 15 Pro Max",
        "iPhone17,1": "iPhone 16 Pro", "iPhone17,2": "iPhone 16 Pro Max",
        "iPhone17,3": "iPhone 16", "iPhone17,4": "iPhone 16 Plus", "iPhone17,5": "iPhone 16e",
        "iPhone18,1": "iPhone 17 Pro", "iPhone18,2": "iPhone 17 Pro Max",
        "iPhone18,3": "iPhone 17", "iPhone18,4": "iPhone Air",
    ]
}

/// One device's row in `performance.json`.
struct PerformanceDeviceRecord: Equatable, Sendable {
    var info: PerformanceDeviceInfo
    var firstSeen: Int
    var lastUpdated: Int
    var series: [PerformanceSeries]

    func series(for key: PerformanceSeriesKey) -> PerformanceSeries? {
        series.first { $0.key == key }
    }

    /// Appends into each series' ring, creating series as needed.
    /// `deduplicate` skips samples the series already holds (same time and
    /// values) — for adopting a row that may overlap this one.
    mutating func append(_ pending: [PerformanceSeriesKey: [PerformanceSample]], now: Int,
                         deduplicate: Bool = false) {
        for (key, samples) in pending where !samples.isEmpty {
            let index: Int
            if let existing = series.firstIndex(where: { $0.key == key }) {
                index = existing
            } else {
                series.append(PerformanceSeries(key: key, samples: []))
                index = series.count - 1
            }
            if deduplicate {
                series[index].appendDeduplicated(samples)
            } else {
                series[index].append(contentsOf: samples)
            }
        }
        lastUpdated = now
    }
}

extension PerformanceDeviceRecord: Codable {
    private enum CodingKeys: String, CodingKey {
        case deviceName, platform, chip, hardwareModel, memoryBytes, osVersion, appVersion
        case firstSeen, lastUpdated, series
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        info = PerformanceDeviceInfo(
            deviceName: (try? c.decodeIfPresent(String.self, forKey: .deviceName)) ?? "Mac",
            platform: (try? c.decodeIfPresent(String.self, forKey: .platform)) ?? "macOS",
            chip: (try? c.decodeIfPresent(String.self, forKey: .chip)) ?? "",
            hardwareModel: (try? c.decodeIfPresent(String.self, forKey: .hardwareModel)) ?? "",
            memoryBytes: (try? c.decodeIfPresent(Int64.self, forKey: .memoryBytes)) ?? 0,
            osVersion: (try? c.decodeIfPresent(String.self, forKey: .osVersion)) ?? "",
            appVersion: (try? c.decodeIfPresent(String.self, forKey: .appVersion)) ?? ""
        )
        firstSeen = (try? c.decodeIfPresent(Int.self, forKey: .firstSeen)) ?? 0
        lastUpdated = (try? c.decodeIfPresent(Int.self, forKey: .lastUpdated)) ?? 0
        series = ((try? c.decodeIfPresent(LossyArray<PerformanceSeries>.self, forKey: .series))?
            .elements) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(info.deviceName, forKey: .deviceName)
        try c.encode(info.platform, forKey: .platform)
        try c.encode(info.chip, forKey: .chip)
        try c.encode(info.hardwareModel, forKey: .hardwareModel)
        try c.encode(info.memoryBytes, forKey: .memoryBytes)
        try c.encode(info.osVersion, forKey: .osVersion)
        try c.encode(info.appVersion, forKey: .appVersion)
        try c.encode(firstSeen, forKey: .firstSeen)
        try c.encode(lastUpdated, forKey: .lastUpdated)
        try c.encode(series, forKey: .series)
    }
}

// MARK: - Lossy decoding helpers

/// Decodes an array element by element, dropping the ones that fail, so one
/// malformed sample (hand-edited, half-synced, from a future build) costs that
/// sample and not the file.
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element]

    /// Accepts any JSON value without reading it — decoding one is how an
    /// unkeyed container is moved past an element, since a failed `decode`
    /// leaves the cursor where it was.
    private struct Skip: Decodable {
        init(from decoder: Decoder) throws {}
    }

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                out.append(element)
            } else if (try? container.decode(Skip.self)) == nil {
                break  // Can't advance: stop rather than spin.
            }
        }
        elements = out
    }
}

/// A number that tolerates being a string or null.
struct LossyDouble: Decodable {
    var value: Double?

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) {
            value = d.isFinite ? d : nil
        } else if let s = try? c.decode(String.self) {
            value = Double(s)
        } else {
            value = nil
        }
    }
}

// MARK: - Statistics

enum PerformanceStats {
    /// Below this, a p90 is one or two samples wearing a percentile's clothes.
    static let minimumSamplesForP90 = 5

    /// Linear-interpolated percentile (the "type 7" definition spreadsheets
    /// use), `p` in 0...1. nil for an empty input.
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        guard sorted.count > 1 else { return sorted[0] }
        let clamped = min(max(p, 0), 1)
        let rank = clamped * Double(sorted.count - 1)
        let lower = Int(rank.rounded(.down))
        let upper = min(lower + 1, sorted.count - 1)
        let fraction = rank - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }

    /// Median and p90 of a set of values, p90 withheld when there are too few.
    static func summary(_ values: [Double]) -> PerformanceSummary? {
        guard let median = percentile(values, 0.5) else { return nil }
        let p90 = values.count >= minimumSamplesForP90 ? percentile(values, 0.9) : nil
        return PerformanceSummary(count: values.count, median: median, p90: p90)
    }

    /// Fewer generated tokens than this and a decode rate is mostly the first
    /// token's absence: MLX starts its decode clock once the first token is
    /// out, so a four-token reply divides four tokens by the time three took.
    /// Same floor `ChatRoundSpeed` uses.
    static let minimumTokensForRate = 8

    /// Decode tokens per second for one LLM sample, when it can honestly say.
    static func decodeRate(_ sample: PerformanceSample) -> Double? {
        guard let tokens = sample[PerformanceValue.outputTokens],
              let seconds = sample[PerformanceValue.decodeSeconds],
              tokens >= Double(minimumTokensForRate), seconds > 0 else { return nil }
        return tokens / seconds
    }

    /// Processing seconds per second of audio — under 1 is faster than real time.
    static func realTimeFactor(_ sample: PerformanceSample) -> Double? {
        guard let seconds = sample[PerformanceValue.seconds],
              let audio = sample[PerformanceValue.audioSeconds], audio > 0 else { return nil }
        return seconds / audio
    }
}

struct PerformanceSummary: Equatable, Sendable {
    var count: Int
    var median: Double
    var p90: Double?
}
