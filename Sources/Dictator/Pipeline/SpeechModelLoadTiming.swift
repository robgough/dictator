import Foundation

/// Speech-model loads, timed for Settings → Usage → Performance.
///
/// Timed at the callers rather than inside the three services because
/// `ParakeetService` lives in DictatorCore and is shared with iOS and with
/// Dictator Meetings, which time their own work. The two callers that load cold are the launch preload
/// and the pipeline's `loadSpeechModelIfNeeded`; both come through here.
@MainActor
enum SpeechModelLoadTiming {
    /// Loads `modelID`, and records how long it took when this was a genuine
    /// cold load: the model was on disk (otherwise it's a download), nothing
    /// was resident under that id, and no other load was already running (a
    /// caller that joins one would time only the tail of it).
    static func ensureLoaded(_ asr: (engine: any ASREngine, modelID: String),
                             engineName: String, downloaded: Bool) async throws {
        let cold = downloaded && asr.engine.currentModelID != asr.modelID && !asr.engine.isLoading
        let started = ContinuousClock.now
        try await asr.engine.ensureLoaded(modelID: asr.modelID)
        guard cold, asr.engine.currentModelID == asr.modelID else { return }
        PerformanceStore.shared.record(
            PerformanceSeriesKey(category: PerformanceCategory.speechLoad,
                                 model: asr.modelID, kind: engineName),
            [PerformanceValue.seconds: started.duration(to: .now).inSeconds])
    }
}
