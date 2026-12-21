import SwiftUI

/// What a `SetupRecommendation` means for this app's settings and downloads:
/// shared by the onboarding Models step and Settings → Models'
/// "Recommended for this Mac" card, so both apply a pick the same way.
@MainActor
enum SetupApply {
    // MARK: Speech

    static func name(_ s: SetupRecommendation.Speech) -> String {
        switch s {
        case .parakeet(let id): ModelCatalog.parakeet(id: id)?.displayName ?? id
        case .whisper(let id): ModelCatalog.whisper(id: id)?.displayName ?? id
        }
    }

    static func sizeMB(_ s: SetupRecommendation.Speech) -> Int {
        switch s {
        case .parakeet(let id): ModelCatalog.parakeet(id: id)?.approxSizeMB ?? 0
        case .whisper(let id): ModelCatalog.whisper(id: id)?.approxSizeMB ?? 0
        }
    }

    static func ramMB(_ s: SetupRecommendation.Speech) -> Int {
        switch s {
        case .parakeet(let id): ModelCatalog.parakeet(id: id)?.approxRAMMB ?? 0
        case .whisper(let id): ModelCatalog.whisper(id: id)?.approxRAMMB ?? 0
        }
    }

    /// What it costs beyond the download, measured: Turbo was 10–15× slower
    /// than Parakeet on FLEURS and has no live preview.
    static func tradeOff(_ s: SetupRecommendation.Speech) -> String? {
        if case .whisper = s { return "Slower than Parakeet, with no live preview" }
        return nil
    }

    static func current(_ settings: DictatorSettings) -> SetupRecommendation.Speech? {
        switch settings.transcriptionEngine {
        case .parakeet: .parakeet(id: settings.parakeetModelID)
        case .whisper: .whisper(id: settings.whisperModelID)
        case .cohere: nil
        }
    }

    static func state(_ s: SetupRecommendation.Speech, _ manager: ModelManager) -> ModelDownloadState {
        switch s {
        case .parakeet(let id): manager.parakeetStates[id] ?? .unknown
        case .whisper(let id): manager.whisperStates[id] ?? .unknown
        }
    }

    static func download(_ s: SetupRecommendation.Speech, _ manager: ModelManager) {
        switch s {
        case .parakeet(let id): manager.downloadParakeet(id, using: ParakeetServiceHolder.shared)
        case .whisper(let id): manager.downloadWhisper(id, using: TranscriptionServiceHolder.shared)
        }
    }

    static func cancel(_ s: SetupRecommendation.Speech, _ manager: ModelManager) {
        switch s {
        case .parakeet(let id): manager.cancelParakeetDownload(id)
        case .whisper(let id): manager.cancelWhisperDownload(id)
        }
    }

    static func apply(_ s: SetupRecommendation.Speech, to settings: inout DictatorSettings) {
        switch s {
        case .parakeet(let id):
            settings.transcriptionEngine = .parakeet
            settings.parakeetModelID = id
        case .whisper(let id):
            settings.transcriptionEngine = .whisper
            settings.whisperModelID = id
        }
    }

    // MARK: Formatting

    static func name(_ f: SetupRecommendation.Formatting) -> String {
        switch f {
        case .apple: "Apple’s built-in model"
        case .none: "No formatting"
        case .mlx(let id): ModelCatalog.llm(id: id)?.displayName ?? id
        }
    }

    static func sizeMB(_ f: SetupRecommendation.Formatting) -> Int {
        if case .mlx(let id) = f { return ModelCatalog.llm(id: id)?.approxSizeMB ?? 0 }
        return 0
    }

    static func ramMB(_ f: SetupRecommendation.Formatting) -> Int {
        if case .mlx(let id) = f { return ModelCatalog.llm(id: id)?.approxRAMMB ?? 0 }
        return 0
    }

    static func current(_ settings: DictatorSettings) -> SetupRecommendation.Formatting {
        switch settings.llmEngine {
        case .apple: .apple
        case .none: .none
        case .mlx:
            settings.llmModelID == ModelCatalog.noneLLMID ? .none : .mlx(id: settings.llmModelID)
        }
    }

    /// Apple's model and "none" have nothing to download.
    static func state(_ f: SetupRecommendation.Formatting, _ manager: ModelManager) -> ModelDownloadState {
        if case .mlx(let id) = f { return manager.llmStates[id] ?? .unknown }
        return .ready
    }

    static func download(_ f: SetupRecommendation.Formatting, _ manager: ModelManager) {
        if case .mlx(let id) = f { manager.downloadLLM(id, using: MLXLLMServiceHolder.shared) }
    }

    static func cancel(_ f: SetupRecommendation.Formatting, _ manager: ModelManager) {
        if case .mlx(let id) = f { manager.cancelLLMDownload(id) }
    }

    static func apply(_ f: SetupRecommendation.Formatting, to settings: inout DictatorSettings) {
        switch f {
        case .apple: settings.llmEngine = .apple
        case .none: settings.llmEngine = .none
        case .mlx(let id):
            settings.llmEngine = .mlx
            settings.llmModelID = id
        }
    }

    // MARK: Both

    static func recommendation(for settings: DictatorSettings) -> SetupRecommendation {
        ModelCatalog.setupRecommendation(languages: settings.dictationLanguages,
                                         primary: settings.effectivePrimaryDictationLanguage)
    }

    /// "German and English", or nil with no languages chosen.
    static func languagesTitle(_ settings: DictatorSettings) -> String? {
        let languages = settings.dictationLanguages.filter { $0 != .auto }
        guard !languages.isEmpty else { return nil }
        var ordered = languages
        if let primary = settings.effectivePrimaryDictationLanguage, let i = ordered.firstIndex(of: primary) {
            ordered.remove(at: i)
            ordered.insert(primary, at: 0)
        }
        if ordered.count > 3 { return "\(ordered[0].localizedName) and \(ordered.count - 1) more" }
        return SetupRecommendation.list(ordered.map(\.localizedName))
    }

    static func sizeLabel(_ mb: Int) -> String {
        mb >= 1000 ? String(format: "%.1f GB", Double(mb) / 1000) : "\(mb) MB"
    }

    static func isReady(_ state: ModelDownloadState) -> Bool { state == .ready }

    static func progress(_ state: ModelDownloadState) -> Double? {
        switch state {
        case .preparingDownload: 0
        case .downloading(let p): p
        default: nil
        }
    }
}

// MARK: - Settings → Models card

/// "Recommended for this Mac": one row per thing that differs from what we'd
/// pick for the user's languages and memory, each with what it changes and
/// what it costs. Nothing downloads until Switch is clicked, and the setting
/// flips only once the model is ready, so dictation never waits on a
/// download it didn't ask for. "Keep mine" hides it until the
/// recommendation itself changes.
struct SetupRecommendationSection: View {
    @Environment(AppState.self) private var state
    @State private var manager = ModelManager.shared
    /// Rows the user clicked Switch on whose model is still downloading.
    @State private var pendingSpeech = false
    @State private var pendingFormatting = false

    private var rec: SetupRecommendation { SetupApply.recommendation(for: state.settings) }

    private var speechDiffers: Bool {
        guard let current = SetupApply.current(state.settings) else { return false } // Cohere: a Debug choice
        return current != rec.speech
    }

    private var formattingDiffers: Bool { SetupApply.current(state.settings) != rec.formatting }

    var body: some View {
        let rec = rec
        let differs = speechDiffers || formattingDiffers
        if differs, state.settings.dismissedSetupRecommendation != rec.signature {
            Section {
                if speechDiffers {
                    row(title: "Speech",
                        from: SetupApply.current(state.settings).map(SetupApply.name) ?? "",
                        to: SetupApply.name(rec.speech),
                        reason: rec.speechReason,
                        cost: cost(download: SetupApply.isReady(SetupApply.state(rec.speech, manager)) ? 0 : SetupApply.sizeMB(rec.speech),
                                   ram: SetupApply.ramMB(rec.speech),
                                   extra: SetupApply.tradeOff(rec.speech)),
                        downloadState: SetupApply.state(rec.speech, manager),
                        pending: pendingSpeech,
                        onSwitch: { switchSpeech(rec.speech) },
                        onCancel: { pendingSpeech = false; SetupApply.cancel(rec.speech, manager) })
                }
                if formattingDiffers {
                    row(title: "Formatting",
                        from: SetupApply.name(SetupApply.current(state.settings)),
                        to: SetupApply.name(rec.formatting),
                        reason: rec.formattingReason,
                        cost: cost(download: SetupApply.isReady(SetupApply.state(rec.formatting, manager)) ? 0 : SetupApply.sizeMB(rec.formatting),
                                   ram: SetupApply.ramMB(rec.formatting), extra: nil),
                        downloadState: SetupApply.state(rec.formatting, manager),
                        pending: pendingFormatting,
                        onSwitch: { switchFormatting(rec.formatting) },
                        onCancel: { pendingFormatting = false; SetupApply.cancel(rec.formatting, manager) })
                }
                HStack {
                    Spacer()
                    Button("Keep mine") {
                        state.settings.dismissedSetupRecommendation = rec.signature
                        state.save()
                    }
                    .help("Hides this until your languages or the recommendation change.")
                    if speechDiffers && formattingDiffers {
                        Button("Make both changes") {
                            switchSpeech(rec.speech)
                            switchFormatting(rec.formatting)
                        }
                    }
                }
            } header: {
                Text(SetupApply.languagesTitle(state.settings).map { "Recommended for \($0) on this Mac" } ?? "Recommended for this Mac")
            }
            .onChange(of: SetupApply.state(rec.speech, manager)) { _, new in
                if pendingSpeech, new == .ready { finishSpeech(rec.speech) }
            }
            .onChange(of: SetupApply.state(rec.formatting, manager)) { _, new in
                if pendingFormatting, new == .ready { finishFormatting(rec.formatting) }
            }
        }
    }

    private func cost(download: Int, ram: Int, extra: String?) -> String {
        var parts: [String] = []
        if download > 0 { parts.append("\(SetupApply.sizeLabel(download)) download") }
        if ram > 0 { parts.append("\(SetupApply.sizeLabel(ram)) memory") }
        if let extra { parts.append(extra) }
        return parts.isEmpty ? "Nothing to download" : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func row(title: String, from: String, to: String, reason: String, cost: String,
                     downloadState: ModelDownloadState, pending: Bool,
                     onSwitch: @escaping () -> Void, onCancel: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(title): \(from) → \(to)")
                    .font(.system(size: 13, weight: .semibold))
                Text(reason)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(cost)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 8)
            if pending, let p = SetupApply.progress(downloadState) {
                HStack(spacing: 6) {
                    ProgressView(value: p).frame(width: 70)
                    Button("Cancel", action: onCancel).controlSize(.small)
                }
            } else {
                Button("Switch", action: onSwitch)
                    .help(SetupApply.isReady(downloadState) ? "Switches now." : "Downloads it, then switches when it’s ready.")
            }
        }
        .padding(.vertical, 2)
    }

    private func switchSpeech(_ s: SetupRecommendation.Speech) {
        if SetupApply.isReady(SetupApply.state(s, manager)) { finishSpeech(s); return }
        pendingSpeech = true
        SetupApply.download(s, manager)
    }

    private func switchFormatting(_ f: SetupRecommendation.Formatting) {
        if SetupApply.isReady(SetupApply.state(f, manager)) { finishFormatting(f); return }
        pendingFormatting = true
        SetupApply.download(f, manager)
    }

    private func finishSpeech(_ s: SetupRecommendation.Speech) {
        pendingSpeech = false
        SetupApply.apply(s, to: &state.settings)
        state.save()
    }

    private func finishFormatting(_ f: SetupRecommendation.Formatting) {
        pendingFormatting = false
        SetupApply.apply(f, to: &state.settings)
        state.save()
    }
}
