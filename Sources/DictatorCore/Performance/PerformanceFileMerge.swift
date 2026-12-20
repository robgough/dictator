import Foundation

/// Reading and rewriting `performance.json`. Foundation-only, no state, no
/// I/O — `PerformanceStore` does the file access, this does the bytes, so the
/// rules below can be exercised by `scratch/perf-store-check` without the app.
///
/// The three rules that matter, because the file is shared by every Mac on the
/// synced folder and more than one build of the app can be writing it:
///
/// 1. **A device only ever replaces its own row.** Other rows are carried
///    through as a generic JSON tree (`PerformanceJSON`), never through the record
///    type, so an older build can't strip fields a newer one wrote on another
///    Mac.
/// 2. **An existing file that can't be parsed is never overwritten.** Only a
///    file that isn't there starts fresh. A half-synced or evicted file that
///    reads as garbage must not become an empty file that wipes every other
///    Mac's figures. The caller keeps its samples and tries again later.
/// 3. **Samples merge into what's on disk**, read fresh at every write, so a
///    sample recorded before anything was loaded can't replace the row.
/// 4. **Two apps on one Mac share a row.** Dictator and Dictator Meetings
///    both write this device's row; `PerformanceStore` holds a per-Mac file
///    lock across read, merge and write so neither can write over the other's
///    fresh samples with a stale read. Merging appends, so whichever writes
///    second simply adds to what the first wrote.
enum PerformanceFile {
    static let schemaVersion = 1
    static let filename = "performance.json"

    enum MergeError: Error {
        /// The existing file isn't a JSON object we understand. Don't write.
        case unreadableExisting
    }

    /// The bytes to write, given what's on disk now (`nil` = no file).
    static func merged(
        existing: Data?,
        deviceKey: String,
        info: PerformanceDeviceInfo,
        pending: [PerformanceSeriesKey: [PerformanceSample]],
        now: Int,
        deduplicate: Bool = false
    ) throws -> Data {
        var top: [String: PerformanceJSON] = [:]
        if let existing {
            guard let object = try? JSONDecoder().decode([String: PerformanceJSON].self, from: existing) else {
                throw MergeError.unreadableExisting
            }
            top = object
        }
        var devices: [String: PerformanceJSON] = [:]
        if case .object(let existingDevices)? = top["devices"] { devices = existingDevices }

        var record: PerformanceDeviceRecord
        if let mine = devices[deviceKey],
           let data = try? JSONEncoder().encode(mine),
           let decoded = try? JSONDecoder().decode(PerformanceDeviceRecord.self, from: data) {
            record = decoded
        } else {
            record = PerformanceDeviceRecord(info: info, firstSeen: now, lastUpdated: now, series: [])
        }
        // The name, OS and app version move; keep the row describing today.
        record.info = info
        record.append(pending, now: now, deduplicate: deduplicate)

        devices[deviceKey] = try JSONDecoder().decode(PerformanceJSON.self, from: JSONEncoder().encode(record))
        top["devices"] = .object(devices)
        // Never lower it: a newer build's file stays marked as one.
        var version = schemaVersion
        if case .int(let existingVersion)? = top["schemaVersion"] { version = max(version, Int(existingVersion)) }
        top["schemaVersion"] = .int(Int64(version))
        // JSONEncoder, not JSONSerialization: the latter re-prints a rounded
        // 1.2346 as 1.2345999999999999. Compact rather than pretty: 300
        // samples a series, pretty-printed, is mostly whitespace.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(top)
    }

    /// One device's series out of a file, as pending samples — for carrying
    /// that device's row into another folder's file with `merged(…,
    /// deduplicate: true)`. Empty when the file or the row won't decode.
    static func series(of deviceKey: String, in data: Data) -> [PerformanceSeriesKey: [PerformanceSample]] {
        guard let record = (try? devices(in: data))?[deviceKey] else { return [:] }
        var out: [PerformanceSeriesKey: [PerformanceSample]] = [:]
        for series in record.series { out[series.key, default: []].append(contentsOf: series.samples) }
        return out
    }

    /// Every device's row, for display. A row that won't decode is skipped,
    /// not fatal. Throws only when the file as a whole isn't JSON.
    static func devices(in data: Data) throws -> [String: PerformanceDeviceRecord] {
        let envelope = try JSONDecoder().decode(Envelope.self, from: data)
        return envelope.devices.compactMapValues(\.record)
    }

    private struct Envelope: Decodable {
        var devices: [String: LossyRecord]

        private enum CodingKeys: String, CodingKey { case devices }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            devices = (try? c.decodeIfPresent([String: LossyRecord].self, forKey: .devices)) ?? [:]
        }
    }

    private struct LossyRecord: Decodable {
        var record: PerformanceDeviceRecord?
        init(from decoder: Decoder) throws {
            record = try? PerformanceDeviceRecord(from: decoder)
        }
    }
}

/// Any JSON value, so rows this build doesn't own round-trip without being
/// understood. Integers are kept apart from doubles so a byte count doesn't
/// come back as `5.1539607552e10`.
enum PerformanceJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([PerformanceJSON])
    case object([String: PerformanceJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int64.self) { self = .int(i) }
        else if let d = try? c.decode(Double.self) { self = .double(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([PerformanceJSON].self) { self = .array(a) }
        else { self = .object(try c.decode([String: PerformanceJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}
