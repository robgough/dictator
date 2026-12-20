import Foundation

/// One device's samples boiled down to the rows Settings → Usage shows.
/// Foundation-only, like the rest of `Performance/` bar the store, so the
/// grouping and percentile choices are checkable headlessly.
///
/// Rows are ordered by when the model was last used, newest first: the model
/// someone is running today belongs at the top, not the one with the most
/// samples from three months ago.
struct PerformanceReport: Equatable, Sendable {
    struct LLMRow: Equatable, Sendable, Identifiable {
        var id: String { kind ?? model }
        var model: String
        /// nil on a model's summary row; the call kind on its breakdown rows.
        var kind: String?
        var count: Int
        var tokensPerSecond: PerformanceSummary?
        var timeToFirstToken: PerformanceSummary?
        var seconds: PerformanceSummary?
        var lastUsed: Int
    }

    struct LLMModel: Equatable, Sendable, Identifiable {
        var id: String { total.model }
        var total: LLMRow
        var byKind: [LLMRow]
        var load: PerformanceSummary?
        /// No token counts from this engine (Apple Foundation Models).
        var reportsTokens: Bool
    }

    struct SpeechRow: Equatable, Sendable, Identifiable {
        var id: String { engine + "/" + model }
        var engine: String
        var model: String
        var count: Int
        var seconds: PerformanceSummary?
        var realTimeFactor: PerformanceSummary?
        var load: PerformanceSummary?
        var lastUsed: Int
    }

    struct DictationRow: Equatable, Sendable, Identifiable {
        var id: String { [llm, speech, style].joined(separator: "/") }
        var llm: String
        var speech: String
        var style: String
        /// Warm dictations only — the ones `seconds` summarises.
        var count: Int
        var seconds: PerformanceSummary?
        var lastUsed: Int
    }

    /// Dictator Meetings' long-audio work: transcribing a meeting (live or
    /// after the call) and diarizing a track. One row per model and phase.
    struct MeetingAudioRow: Equatable, Sendable, Identifiable {
        var id: String { category + "/" + phase + "/" + model }
        var category: String
        var model: String
        /// `live`/`post` for transcription; empty for diarization, whose
        /// tracks pool (the work per second of audio doesn't depend on whose
        /// voice it is).
        var phase: String
        var count: Int
        /// Seconds of audio per run.
        var audio: PerformanceSummary?
        var seconds: PerformanceSummary?
        var realTimeFactor: PerformanceSummary?
        var lastUsed: Int
    }

    /// The kinds a model's summary row takes its first-token and per-call
    /// figures from: the dictation passes. Those two depend on the prompt far
    /// more than on the model, so pooling a 4-token paragraph reply with a
    /// chat round and a meeting summary would describe none of them. Decode
    /// speed doesn't, and is pooled across everything.
    static let dictationPassKinds: Set<String> = ["format", "polish", "messages", "custom", "translate", "pass"]

    var llms: [LLMModel] = []
    var speech: [SpeechRow] = []
    var dictation: [DictationRow] = []
    var meetingAudio: [MeetingAudioRow] = []

    var isEmpty: Bool { llms.isEmpty && speech.isEmpty && dictation.isEmpty && meetingAudio.isEmpty }

    init(record: PerformanceDeviceRecord) {
        let byCategory = Dictionary(grouping: record.series, by: \.key.category)

        // Loads, keyed by model.
        func loads(_ category: String) -> [String: [PerformanceSample]] {
            Dictionary(grouping: byCategory[category] ?? [], by: \.key.model)
                .mapValues { $0.flatMap(\.samples) }
        }
        let llmLoads = loads(PerformanceCategory.llmLoad)
        let speechLoads = loads(PerformanceCategory.speechLoad)
        func loadSummary(_ samples: [PerformanceSample]?) -> PerformanceSummary? {
            PerformanceStats.summary((samples ?? []).compactMap { $0[PerformanceValue.seconds] })
        }

        // LLMs: one row per model pooling every kind, then a row per kind.
        let llmSeries = Dictionary(grouping: byCategory[PerformanceCategory.llm] ?? [], by: \.key.model)
        llms = llmSeries.map { model, series in
            func row(_ samples: [PerformanceSample], kind: String?,
                     timedSamples: [PerformanceSample]? = nil) -> LLMRow {
                let timed = timedSamples ?? samples
                return LLMRow(
                    model: model, kind: kind, count: samples.count,
                    tokensPerSecond: PerformanceStats.summary(samples.compactMap(PerformanceStats.decodeRate)),
                    timeToFirstToken: PerformanceStats.summary(
                        timed.compactMap { $0[PerformanceValue.timeToFirstToken] }),
                    seconds: PerformanceStats.summary(timed.compactMap { $0[PerformanceValue.seconds] }),
                    lastUsed: samples.map(\.t).max() ?? 0)
            }
            let all = series.flatMap(\.samples)
            // A model that has never run a dictation pass (one only Meetings
            // or the iPhone uses) times its row over everything it did run,
            // rather than showing dashes.
            let dictationPasses = series.filter { Self.dictationPassKinds.contains($0.key.kind) }.flatMap(\.samples)
            let passes = dictationPasses.isEmpty ? all : dictationPasses
            let kinds = Dictionary(grouping: series, by: \.key.kind)
                .map { kind, s in row(s.flatMap(\.samples), kind: kind) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : ($0.kind ?? "") < ($1.kind ?? "") }
            return LLMModel(
                total: row(all, kind: nil, timedSamples: passes), byKind: kinds, load: loadSummary(llmLoads[model]),
                reportsTokens: all.contains { $0[PerformanceValue.outputTokens] != nil })
        }
        // A model that has only ever been loaded still gets a row for its load.
        for (model, samples) in llmLoads where llmSeries[model] == nil {
            llms.append(LLMModel(
                total: LLMRow(model: model, kind: nil, count: 0, lastUsed: samples.map(\.t).max() ?? 0),
                byKind: [], load: loadSummary(samples), reportsTokens: true))
        }
        llms.sort { $0.total.lastUsed > $1.total.lastUsed }

        let speechSeries = Dictionary(grouping: byCategory[PerformanceCategory.speech] ?? [],
                                      by: { $0.key.kind + "/" + $0.key.model })
        speech = speechSeries.values.compactMap { series in
            guard let first = series.first else { return nil }
            let samples = series.flatMap(\.samples)
            return SpeechRow(
                engine: first.key.kind, model: first.key.model, count: samples.count,
                seconds: PerformanceStats.summary(samples.compactMap { $0[PerformanceValue.seconds] }),
                realTimeFactor: PerformanceStats.summary(samples.compactMap(PerformanceStats.realTimeFactor)),
                load: loadSummary(speechLoads[first.key.model]),
                lastUsed: samples.map(\.t).max() ?? 0)
        }
        let speechModels = Set(speech.map(\.model))
        for series in byCategory[PerformanceCategory.speechLoad] ?? [] where !speechModels.contains(series.key.model) {
            guard !speech.contains(where: { $0.model == series.key.model }) else { continue }
            speech.append(SpeechRow(
                engine: series.key.kind, model: series.key.model, count: 0,
                load: loadSummary(speechLoads[series.key.model]),
                lastUsed: series.samples.map(\.t).max() ?? 0))
        }
        speech.sort { $0.lastUsed > $1.lastUsed }

        dictation = (byCategory[PerformanceCategory.dictation] ?? []).compactMap { series in
            // A dictation that had to load a model measures the load, which has
            // its own row; leaving it in would make every p90 a cold start.
            let warm = series.samples.filter { ($0[PerformanceValue.coldLoad] ?? 0) == 0 }
            guard !warm.isEmpty else { return nil }
            return DictationRow(
                llm: series.key.model, speech: series.key.secondary, style: series.key.kind,
                count: warm.count,
                seconds: PerformanceStats.summary(warm.compactMap { $0[PerformanceValue.seconds] }),
                lastUsed: warm.map(\.t).max() ?? 0)
        }
        .sorted { $0.lastUsed > $1.lastUsed }

        func audioRows(_ category: String, byPhase: Bool) -> [MeetingAudioRow] {
            let grouped = Dictionary(grouping: byCategory[category] ?? [],
                                     by: { (byPhase ? $0.key.kind : "") + "/" + $0.key.model })
            return grouped.values.compactMap { series in
                guard let first = series.first else { return nil }
                let samples = series.flatMap(\.samples)
                guard !samples.isEmpty else { return nil }
                return MeetingAudioRow(
                    category: category, model: first.key.model, phase: byPhase ? first.key.kind : "",
                    count: samples.count,
                    audio: PerformanceStats.summary(samples.compactMap { $0[PerformanceValue.audioSeconds] }),
                    seconds: PerformanceStats.summary(samples.compactMap { $0[PerformanceValue.seconds] }),
                    realTimeFactor: PerformanceStats.summary(samples.compactMap(PerformanceStats.realTimeFactor)),
                    lastUsed: samples.map(\.t).max() ?? 0)
            }
            .sorted { $0.lastUsed > $1.lastUsed }
        }
        meetingAudio = audioRows(PerformanceCategory.meetingSpeech, byPhase: true)
            + audioRows(PerformanceCategory.diarization, byPhase: false)
    }
}
