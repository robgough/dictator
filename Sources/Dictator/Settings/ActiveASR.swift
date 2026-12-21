import Foundation

@MainActor
extension DictatorSettings {
    /// The selected speech-to-text engine and the model id it runs with. Every
    /// caller that transcribes for the dictation app (pipeline, chat, mic test,
    /// dictionary tester, menu bar) goes through this one switch.
    var activeASR: (engine: any ASREngine, modelID: String) {
        switch transcriptionEngine {
        case .whisper: return (TranscriptionServiceHolder.shared, whisperModelID)
        case .parakeet: return (ParakeetServiceHolder.shared, parakeetModelID)
        case .cohere: return (CohereServiceHolder.shared, cohereModelID)
        }
    }

    /// Whether the live HUD preview can run: it re-transcribes the growing
    /// buffer every 0.7 s, which only the Neural Engine models are fast enough
    /// for.
    var activeASRSupportsInterim: Bool {
        transcriptionEngine != .whisper
    }

    /// Display name of the selected transcription model.
    var activeASRDisplayName: String {
        switch transcriptionEngine {
        case .whisper: return ModelCatalog.whisper(id: whisperModelID)?.displayName ?? whisperModelID
        case .parakeet: return ModelCatalog.parakeet(id: parakeetModelID)?.displayName ?? parakeetModelID
        case .cohere: return ModelCatalog.cohere(id: cohereModelID)?.displayName ?? cohereModelID
        }
    }
}

@MainActor
extension ModelManager {
    /// Why the selected speech model can't be used yet, or nil when it can.
    /// Checked before recording: the engines would otherwise download inside
    /// `ensureLoaded`, unprompted, next to any download already running, and
    /// under a transcription time limit that would abort it.
    func speechModelProblem(_ settings: DictatorSettings) -> (message: String, isDownloading: Bool)? {
        let (engine, id) = settings.activeASR
        if engine.currentModelID == id { return nil }
        return problem(name: settings.activeASRDisplayName) { self.activeASRState(settings) }
    }

    /// The same for the MLX formatting model. Always nil for Apple's model and
    /// for no model.
    func formattingModelProblem(_ settings: DictatorSettings) -> (message: String, isDownloading: Bool)? {
        guard settings.llmEngine == .mlx else { return nil }
        let id = settings.llmModelID
        if MLXLLMServiceHolder.shared.isLoaded(modelID: id) { return nil }
        return problem(name: ModelCatalog.llm(id: id)?.displayName ?? id) { self.llmStates[id] }
    }

    private func problem(name: String, state: () -> ModelDownloadState?) -> (message: String, isDownloading: Bool)? {
        if state() == .ready { return nil }
        // The cached state may predate files that arrived another way.
        refreshCachedStates()
        switch state() {
        // nil: not in the catalog (a hand-edited id). Let the engine try.
        case nil, .ready: return nil
        case .preparingDownload: return ("\(name) is still downloading.", true)
        case .downloading(let p): return ("\(name) is still downloading (\(Int(p * 100))%).", true)
        default: return ("\(name) isn’t downloaded yet.", false)
        }
    }

    /// Download state of the selected transcription model.
    func activeASRState(_ settings: DictatorSettings) -> ModelDownloadState? {
        switch settings.transcriptionEngine {
        case .whisper: return whisperStates[settings.whisperModelID]
        case .parakeet: return parakeetStates[settings.parakeetModelID]
        case .cohere: return cohereStates[settings.cohereModelID]
        }
    }
}
