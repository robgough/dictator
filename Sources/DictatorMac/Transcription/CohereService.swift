import CoreML
import Foundation
@preconcurrency import FluidAudio

/// Cohere Transcribe 2.0 Nano speech-to-text (FluidAudio's `CoherePipeline`, Core ML
/// on the Neural Engine). Mirrors `ParakeetService`'s surface so it slots into
/// Pipeline through `ASREngine`.
///
/// Dictation only: Meetings needs Parakeet's word timings and borrows its
/// `AsrModels`, neither of which this has.
///
/// Things measured in scratch/cohere-transcribe-check that shape this class:
/// - Every call encodes one fixed 35 s window, however short the clip (~60 ms
///   on the ANE for Nano). That's why the full 2.0 isn't offered: ~0.7 s even
///   for a snapshot, 1–2 s per dictation.
/// - The first load compiles the encoder for the Neural Engine: ~17 s on an
///   M5 Pro, and FluidAudio measured ~3 min for a bigger encoder on an M2.
///   Core ML caches the result in `~/Library/Caches/<bundle id>/
///   com.apple.e5rt.e5bundlecache/<compiler build>/`, keyed by the process
///   and the model's path — a rebuilt binary at the same path still hits it,
///   a copied binary or a moved model doesn't, and a new compiler build
///   (macOS update) starts a fresh folder. Later loads take ~0.2 s. (FluidAudio's
///   docs say "a clean process always pays it"; that's what you see when every
///   run has a new binary name or model path, as their CLI benches do.) So
///   loads are shared: a dictation that arrives during that first compile
///   awaits the load already in flight instead of starting a second one.
/// - The first transcription after a cold compile pays a further one-off
///   specialisation, so `ensureLoaded` runs a throwaway one rather than
///   letting the user's first dictation eat it.
/// - On clips under half a second Cohere invents short replies ("Thank
///   you.", "Okay.") where Parakeet returns nothing, so those return "".
/// - Trained on dialogue-heavy text, they sometimes emit an unbalanced `"`
///   (`goodbye," said the rats`); see `stripUnbalancedQuotes`.
@MainActor
@Observable
final class CohereService: ASREngine {
    private(set) var currentModelID: String?
    private(set) var isLoading: Bool = false

    @ObservationIgnored private var models: CoherePipeline.LoadedModels?
    @ObservationIgnored private let pipeline = CoherePipeline()
    /// The load in flight, so concurrent `ensureLoaded` calls share it.
    @ObservationIgnored private var inFlightLoad: (id: String, task: Task<CoherePipeline.LoadedModels, Error>)?

    /// Below this, Cohere hallucinates rather than return nothing.
    nonisolated static let minimumSamples = 8_000   // 0.5 s at 16 kHz

    static func checkpoint(forID id: String) -> CohereAsrConfig.Model? {
        switch id {
        case "cohere-transcribe-2.0-nano": return .transcribe2Nano
        default: return nil
        }
    }

    /// `<cohereRoot>/<id>/`. FluidAudio's `ModelHub.download` adds the repo
    /// folder and its precision subfolder (`q8` / `f16`) underneath.
    static func storageURL(forID id: String) -> URL {
        ModelStorage.cohereRoot().appendingPathComponent(id, isDirectory: true)
    }

    /// The folder holding the compiled bundles and vocabulary.
    static func modelDirectory(forID id: String) -> URL? {
        guard let checkpoint = checkpoint(forID: id) else { return nil }
        return storageURL(forID: id).appendingPathComponent(checkpoint.repo.folderName, isDirectory: true)
    }

    /// Written once `ModelHub.download` returns. An interrupted download leaves
    /// bundles whose small files are final but whose weights are still
    /// `.partial` (or not started), so file presence alone can't tell a
    /// cancelled download from a finished one; FluidAudio's own
    /// completeness check isn't public.
    nonisolated static let completeMarker = ".dictator-download-complete"

    /// Whether the model finished downloading and its required files are still
    /// there — checked locally, so loading an installed model never touches
    /// the network.
    static func modelsExist(id: String) -> Bool {
        guard let dir = modelDirectory(forID: id) else { return false }
        let fm = FileManager.default
        guard fm.fileExists(atPath: storageURL(forID: id).appendingPathComponent(completeMarker).path) else {
            return false
        }
        return ModelNames.CohereTranscribe.requiredModels.allSatisfy {
            fm.fileExists(atPath: dir.appendingPathComponent($0).path)
        }
    }

    func download(modelID: String, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let checkpoint = Self.checkpoint(forID: modelID) else { throw Self.unknown(modelID) }
        let onFraction: @Sendable (Double) -> Void = { fraction in
            Task { @MainActor in progress(fraction) }
        }
        try await Self.runDownload(checkpoint: checkpoint, to: Self.storageURL(forID: modelID), onFraction: onFraction)
        try Task.checkCancellation()
    }

    func ensureLoaded(modelID: String) async throws {
        if currentModelID == modelID, models != nil { return }
        guard let checkpoint = Self.checkpoint(forID: modelID),
              let dir = Self.modelDirectory(forID: modelID) else { throw Self.unknown(modelID) }

        let task: Task<CoherePipeline.LoadedModels, Error>
        if let inFlight = inFlightLoad, inFlight.id == modelID {
            task = inFlight.task
        } else {
            inFlightLoad?.task.cancel()
            models = nil
            currentModelID = nil
            let pipeline = self.pipeline
            task = Task {
                if !Self.modelsExist(id: modelID) {
                    try await Self.runDownload(checkpoint: checkpoint, to: Self.storageURL(forID: modelID),
                                               onFraction: { _ in })
                }
                let loaded = try await Self.load(checkpoint: checkpoint, from: dir)
                // Pay the first-inference Neural Engine specialisation now.
                _ = try? await pipeline.transcribe(audio: [Float](repeating: 0, count: 16_000), models: loaded,
                                                   language: .english, transcriptMode: .clean)
                return loaded
            }
            inFlightLoad = (modelID, task)
        }

        isLoading = true
        defer { isLoading = inFlightLoad != nil }
        do {
            let loaded = try await task.value
            // A different model may have been asked for while this one loaded.
            if inFlightLoad?.id == modelID {
                models = loaded
                currentModelID = modelID
                inFlightLoad = nil
            } else if currentModelID != modelID {
                throw CancellationError()
            }
        } catch {
            if inFlightLoad?.id == modelID { inFlightLoad = nil }
            throw error
        }
    }

    func unload(modelID: String) {
        if inFlightLoad?.id == modelID {
            inFlightLoad?.task.cancel()
            inFlightLoad = nil
            isLoading = false
        }
        guard currentModelID == modelID else { return }
        models = nil
        currentModelID = nil
    }

    func transcribe(samples: [Float], modelID: String, language: DictationLanguage) async throws -> String {
        guard samples.count >= Self.minimumSamples else { return "" }
        try await ensureLoaded(modelID: modelID)
        guard let models else {
            throw NSError(domain: "Dictator", code: 11,
                          userInfo: [NSLocalizedDescriptionKey: "Cohere Transcribe not loaded"])
        }
        // Clean, not verbatim: Parakeet Ultra (the default) already drops
        // "um / uh", and verbatim Cohere keeps them plus "you know" and
        // stutters — measured on real conversational audio — so Raw style
        // would read worse than the engine it sits next to.
        let result = try await pipeline.transcribeLong(
            audio: samples, models: models, language: Self.cohereLanguage(language),
            transcriptMode: .clean)
        return Self.stripUnbalancedQuotes(result.text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// `.auto`, and any language Cohere wasn't trained on, map to nil — the
    /// model's own language detection — rather than forcing English.
    nonisolated static func cohereLanguage(_ language: DictationLanguage) -> CohereAsrConfig.Language? {
        guard let code = language.asrCode else { return nil }
        return CohereAsrConfig.Language(rawValue: code)
    }

    /// Drop straight double quotes when they don't pair up. A dictation almost
    /// never contains a quotation, and a lone `"` mid-sentence is the model
    /// reproducing fiction-style dialogue punctuation, which would otherwise
    /// paste straight into the user's text in Raw style. Balanced quotes are
    /// left alone.
    nonisolated static func stripUnbalancedQuotes(_ text: String) -> String {
        guard text.filter({ $0 == "\"" }).count % 2 == 1 else { return text }
        return text.replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func unknown(_ id: String) -> NSError {
        NSError(domain: "Dictator", code: 10,
                userInfo: [NSLocalizedDescriptionKey: "Unknown Cohere model: \(id)"])
    }

    // MARK: - Nonisolated bridge

    private nonisolated static func runDownload(
        checkpoint: CohereAsrConfig.Model,
        to directory: URL,
        onFraction: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await ModelHub.download(checkpoint.repo, to: directory, progressHandler: { p in
            onFraction(p.fractionCompleted)
        })
        try Task.checkCancellation()
        try Data().write(to: directory.appendingPathComponent(completeMarker))
    }

    private nonisolated static func load(
        checkpoint: CohereAsrConfig.Model, from dir: URL
    ) async throws -> CoherePipeline.LoadedModels {
        try await CoherePipeline.loadModels(encoderDir: dir, decoderDir: dir, vocabDir: dir, model: checkpoint)
    }
}
