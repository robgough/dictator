import Foundation
@preconcurrency import FluidAudio

/// One word from a word-aligned ASR pass with its time range in seconds from
/// the start of the supplied sample buffer. Used by the meetings pipeline
/// for diarizer alignment — not surfaced in the dictation path.
public struct TimedWord: Sendable, Equatable {
    public let start: TimeInterval
    public let end: TimeInterval
    public let text: String

    public init(start: TimeInterval, end: TimeInterval, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Parakeet TDT speech-to-text. Mirrors the surface of `TranscriptionService`
/// so both engines slot into Pipeline through the same protocol.
///
/// Storage layout. FluidAudio's `AsrModels.download(to:)` writes the CoreML
/// bundles into `<targetDir>.deletingLastPathComponent()/<repo.folderName>/`,
/// i.e. it treats the supplied URL as the *final repo dir* and uses its parent
/// as the working root. We pass `ModelStorage.parakeetRoot()/<id>` so every
/// variant lives at `~/Library/Application Support/Dictator/Models/parakeet/<id>/`
/// alongside the existing whisper/llm trees.
@MainActor
@Observable
final class ParakeetService: ASREngine {
    /// ID of the model currently held in memory (nil when nothing loaded).
    private(set) var currentModelID: String?
    /// True while `ensureLoaded` is running. Drives the Verify-button spinner.
    private(set) var isLoading: Bool = false

    @ObservationIgnored private(set) var models: AsrModels?
    @ObservationIgnored private var manager: AsrManager?

    /// The already-loaded weights for `modelID`, or nil if nothing (or a
    /// different model) is loaded. Non-forcing — unlike `loadedModels(forID:)`
    /// this never triggers a load. The meeting ASR service borrows these so a
    /// second `AsrManager` can share the dictation weights instead of loading a
    /// second copy. `AsrModels` is a value of CoreML model references, so the
    /// borrow is cheap and the two managers run concurrently on the ANE safely.
    func loadedModelsIfReady(modelID: String) -> AsrModels? {
        guard currentModelID == modelID else { return nil }
        return models
    }

    /// Ensure the models are downloaded and loaded; return them so a sibling
    /// component (e.g. the streaming service) can share the weight load.
    func loadedModels(forID modelID: String) async throws -> AsrModels {
        try await ensureLoaded(modelID: modelID)
        guard let models else {
            throw NSError(domain: "Dictator", code: 12,
                          userInfo: [NSLocalizedDescriptionKey: "Parakeet models not loaded"])
        }
        return models
    }

    /// Resolve a catalogue ID to the FluidAudio version enum. Catalogue IDs
    /// happen to be the same string as `AsrModelVersion.repo.folderName`,
    /// so we match on that to stay loosely coupled to FluidAudio's naming.
    static func version(forID id: String) -> AsrModelVersion? {
        switch id {
        case "parakeet-tdt-0.6b-v3": return .v3
        case "parakeet-tdt-0.6b-v2": return .v2
        case "parakeet-ultra": return .ultra
        default: return nil
        }
    }

    /// Directory FluidAudio reads/writes for this variant. Both `download`
    /// and `load` are called with the same URL.
    static func storageURL(forID id: String) -> URL {
        ModelStorage.parakeetRoot().appendingPathComponent(id, isDirectory: true)
    }

    /// Whether all required model files for `id` are on disk.
    static func modelsExist(id: String) -> Bool {
        guard let version = version(forID: id) else { return false }
        return AsrModels.modelsExist(at: storageURL(forID: id), version: version)
    }

    /// Download the model files (no load) and report fractional progress.
    func download(modelID: String, progress: @escaping @MainActor (Double) -> Void) async throws {
        guard let version = Self.version(forID: modelID) else {
            throw NSError(domain: "Dictator", code: 10,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown Parakeet model: \(modelID)"])
        }
        let onFraction: @Sendable (Double) -> Void = { fraction in
            Task { @MainActor in progress(fraction) }
        }
        try await Self.runDownload(
            version: version,
            to: Self.storageURL(forID: modelID),
            onFraction: onFraction
        )
    }

    /// Load the model into memory. Downloads first if not already on disk.
    func ensureLoaded(modelID: String) async throws {
        if currentModelID == modelID, manager != nil { return }
        manager = nil
        models = nil
        currentModelID = nil
        isLoading = true
        defer { isLoading = false }

        guard let version = Self.version(forID: modelID) else {
            throw NSError(domain: "Dictator", code: 10,
                          userInfo: [NSLocalizedDescriptionKey: "Unknown Parakeet model: \(modelID)"])
        }

        // downloadAndLoad is idempotent on disk — if the files are already there
        // it short-circuits the network and goes straight to compile + load.
        let loaded = try await AsrModels.downloadAndLoad(
            to: Self.storageURL(forID: modelID),
            version: version
        )
        let mgr = AsrManager(config: .default)
        try await mgr.loadModels(loaded)
        self.models = loaded
        self.manager = mgr
        self.currentModelID = modelID
    }

    /// Drop the in-memory Parakeet pipeline. Called before deleting the
    /// model files from disk so we don't tear them out from under a live
    /// pipeline that's still mmap'ed against them.
    func unload(modelID: String) {
        guard currentModelID == modelID else { return }
        manager = nil
        models = nil
        currentModelID = nil
    }

    /// Transcribe a 16 kHz mono Float32 sample buffer. The recorder already
    /// produces audio in that shape, so no conversion is needed here.
    func transcribe(samples: [Float], modelID: String, language: DictationLanguage = .auto) async throws -> String {
        try await ensureLoaded(modelID: modelID)
        guard let manager else {
            throw NSError(domain: "Dictator", code: 11,
                          userInfo: [NSLocalizedDescriptionKey: "Parakeet not loaded"])
        }
        // TDT decoders are stateful (RNN-T carries hidden state between chunks
        // when streaming). We're doing one-shot per recording, so a fresh state
        // per call is the right semantics — no leakage between dictations.
        var state = try TdtDecoderState()
        let result = try await manager.transcribe(samples, decoderState: &state,
                                                  language: Self.fluidLanguage(language))
        lastWordConfidence = Self.wordConfidence(result.tokenTimings ?? [])
        return result.text
    }

    /// How sure the model was of each word in the last `transcribe`, by its
    /// least certain token (0 to 1). Misheard names score low: under 0.9 caught
    /// 63 of 71 misheard words against 20 of 438 right ones
    /// (`scratch/confidence-check`). Read it straight after the call; the live
    /// preview transcribes through here too.
    @ObservationIgnored private(set) var lastWordConfidence: [String: Float] = [:]

    /// Keyed by the word's lowercased letters; a repeated word keeps its lowest.
    private static func wordConfidence(_ tokens: [TokenTiming]) -> [String: Float] {
        var words: [(text: String, lowest: Float)] = []
        for token in tokens {
            // FluidAudio has already turned Parakeet's word marker into a space.
            if token.token.hasPrefix(" ") || words.isEmpty { words.append(("", 1)) }
            words[words.count - 1].text += token.token
            words[words.count - 1].lowest = min(words[words.count - 1].lowest, token.confidence)
        }
        return Dictionary(words.map { ($0.text.lowercased().filter(\.isLetter), $0.lowest) }, uniquingKeysWith: min)
    }

    /// Map our language enum onto FluidAudio's.
    ///
    /// Theirs is a *script filter* for the v3 decoder, not a model selector —
    /// it stops the joint network emitting Cyrillic mid-Polish-sentence. It
    /// covers fewer languages than we offer, and an unknown code simply
    /// resolves to nil, which is exactly the "no hint" behaviour this call
    /// used unconditionally before.
    private static func fluidLanguage(_ language: DictationLanguage) -> Language? {
        guard let code = language.asrCode else { return nil }
        return Language(rawValue: code)
    }

    /// Word-aligned transcription. Same audio shape as `transcribe(...)` but
    /// surfaces SentencePiece tokens coalesced back into whitespace-separated
    /// words with `(start, end)` timestamps. Used by the meetings pipeline so
    /// the diarizer can attribute each word to a speaker.
    ///
    /// Returns an empty array (not an error) when the model produced no
    /// timing information — callers should fall back to the plain text path
    /// in that case.
    func transcribeWithTimestamps(samples: [Float], modelID: String) async throws -> [TimedWord] {
        try await ensureLoaded(modelID: modelID)
        guard let manager else {
            throw NSError(domain: "Dictator", code: 11,
                          userInfo: [NSLocalizedDescriptionKey: "Parakeet not loaded"])
        }
        var state = try TdtDecoderState()
        let result = try await manager.transcribe(samples, decoderState: &state, language: nil)
        guard let timings = result.tokenTimings, !timings.isEmpty else { return [] }
        return Self.coalesceWords(from: timings)
    }

    /// Coalesce Parakeet's per-token timings into word-level ones.
    ///
    /// Parakeet TDT tokens come out of FluidAudio with SentencePiece's
    /// word-boundary marker (`▁`, U+2581) already rewritten to a leading
    /// space — see `AsrManager.normalizedTimingToken` in FluidAudio. So a
    /// token whose `text` starts with a space opens a new word, and any
    /// token without that space extends the previous one (punctuation,
    /// sub-word continuations).
    ///
    /// We previously looked for the raw `▁` marker, which never matched
    /// the post-normalization tokens — every token got appended to the
    /// first word, producing run-on text like "Areyouready?".
    nonisolated static func coalesceWords(from timings: [TokenTiming]) -> [TimedWord] {
        var words: [TimedWord] = []
        words.reserveCapacity(timings.count / 2)
        for timing in timings {
            let raw = timing.token
            let isNewWord = raw.first == " " || words.isEmpty
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            if isNewWord {
                words.append(TimedWord(start: timing.startTime, end: timing.endTime, text: cleaned))
            } else {
                let last = words.removeLast()
                words.append(TimedWord(start: last.start, end: timing.endTime, text: last.text + cleaned))
            }
        }
        return words
    }

    // MARK: - Nonisolated bridge
    //
    // FluidAudio's progressHandler is `@Sendable (DownloadProgress) -> Void`.
    // We funnel that to a Sendable fraction-only closure so the MainActor
    // hop happens inside the closure body, away from the call site's actor.

    private nonisolated static func runDownload(
        version: AsrModelVersion,
        to directory: URL,
        onFraction: @escaping @Sendable (Double) -> Void
    ) async throws {
        _ = try await AsrModels.download(
            to: directory,
            version: version,
            progressHandler: { p in
                onFraction(p.fractionCompleted)
            }
        )
    }
}
