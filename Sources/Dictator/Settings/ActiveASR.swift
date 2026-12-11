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
    /// Download state of the selected transcription model.
    func activeASRState(_ settings: DictatorSettings) -> ModelDownloadState? {
        switch settings.transcriptionEngine {
        case .whisper: return whisperStates[settings.whisperModelID]
        case .parakeet: return parakeetStates[settings.parakeetModelID]
        case .cohere: return cohereStates[settings.cohereModelID]
        }
    }
}
