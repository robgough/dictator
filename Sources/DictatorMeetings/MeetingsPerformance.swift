import Foundation

/// Dictator Meetings' side of Settings → Performance (`PerformanceStore`).
///
/// Meetings files its figures under the **same device row** as Dictator on
/// this Mac, so the two apps add up to one Mac rather than showing as two. The
/// row key starts with the device id `UsageStatsStore` mints, and that id lives
/// in each app's own preferences domain — so Meetings reads Dictator's domain
/// instead of its own. Both apps are unsandboxed, so `cfprefsd` serves another
/// app's domain to us. When Dictator has never run there's no id yet: the store
/// mints one into Dictator's domain, which Dictator then adopts on its first
/// launch (its `UsageStatsStore` and `PerformanceStore` both read that key).
///
/// Meetings' own `stats.json` counters still use Meetings' own id; that store
/// is untouched by this.
enum MeetingsPerformance {
    /// Dictator's preferences domain, or nil (this app's own) in screenshot
    /// mode, whose throwaway suite must not reach the real one.
    static var deviceIDDefaults: UserDefaults? {
        guard !ScreenshotMode.isActive else { return nil }
        return UserDefaults(suiteName: "net.robgough.Dictator")
    }

    /// Runs `body` with its LLM calls filed under `kind`. A thin spelling of
    /// the task-local so the call sites read as what they are.
    static func llm<T>(_ kind: String,
                       isolation: isolated (any Actor)? = #isolation,
                       _ body: () async throws -> T) async rethrows -> T {
        try await PerformanceContext.$llmKind.withValue(kind, operation: body)
    }

    /// One cloud completion: wall clock and the token counts the API returned.
    /// No first-token or decode time — the request isn't streamed — so a
    /// cloud model shows per-call time and no tokens per second.
    static func recordCloud(model: String, since started: ContinuousClock.Instant,
                            promptTokens: Int?, outputTokens: Int?) {
        var values = [PerformanceValue.seconds: started.duration(to: .now).inSeconds]
        if let promptTokens { values[PerformanceValue.promptTokens] = Double(promptTokens) }
        if let outputTokens { values[PerformanceValue.outputTokens] = Double(outputTokens) }
        PerformanceStore.shared.recordLLM(model: model, defaultKind: PerformanceLLMKind.meetings, values)
    }

    /// One speech or diarization run over `samples` of 16 kHz audio.
    static func recordAudio(category: String, model: String, kind: String,
                            samples: Int, since started: ContinuousClock.Instant) {
        recordAudio(category: category, model: model, kind: kind,
                    audioSeconds: Double(samples) / 16_000,
                    seconds: started.duration(to: .now).inSeconds)
    }

    static func recordAudio(category: String, model: String, kind: String,
                            audioSeconds: Double, seconds: Double) {
        guard audioSeconds > 0, seconds > 0 else { return }
        PerformanceStore.shared.record(
            PerformanceSeriesKey(category: category, model: model, kind: kind),
            [PerformanceValue.seconds: seconds, PerformanceValue.audioSeconds: audioSeconds])
    }
}
