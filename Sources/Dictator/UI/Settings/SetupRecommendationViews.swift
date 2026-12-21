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

    /// What's actually wrong with the current models, if anything. Merely
    /// differing from the recommendation isn't.
    static func issues(_ settings: DictatorSettings, _ rec: SetupRecommendation) -> (speech: String?, formatting: String?) {
        let speech: SetupRecommendation.Speech? = current(settings)   // nil on Cohere, a Debug choice
        let formatting: SetupRecommendation.Formatting = current(settings)
        return (
            speech.flatMap { $0 == rec.speech ? nil
                : SetupRecommendation.speechIssue(current: $0, languages: settings.dictationLanguages) },
            formatting == rec.formatting ? nil
                : SetupRecommendation.formattingIssue(current: formatting, speech: speech ?? rec.speech,
                                                      languages: settings.dictationLanguages,
                                                      memoryTier: SystemMemory.tier,
                                                      memoryLabel: SystemMemory.totalGBLabel)
        )
    }

    /// Not on disk and not already coming.
    static func isIdle(_ state: ModelDownloadState) -> Bool { !isReady(state) && progress(state) == nil }

    /// What downloading this pair would still start, in MB.
    static func remainingMB(_ s: SetupRecommendation.Speech, _ f: SetupRecommendation.Formatting,
                            _ manager: ModelManager) -> Int {
        (isIdle(state(s, manager)) ? sizeMB(s) : 0) + (isIdle(state(f, manager)) ? sizeMB(f) : 0)
    }

    static func progress(_ state: ModelDownloadState) -> Double? {
        switch state {
        case .preparingDownload: 0
        case .downloading(let p): p
        default: nil
        }
    }
}

// MARK: - Pending switches

/// A Switch clicked while its model was still to download. Held here rather
/// than in the view so leaving the pane, or closing Settings, during a 6 GB
/// download still flips the setting once the model is ready. Cancelling or a
/// failed download drops it.
@MainActor @Observable
final class SetupSwitcher {
    static let shared = SetupSwitcher()

    private(set) var pendingSpeech: SetupRecommendation.Speech?
    private(set) var pendingFormatting: SetupRecommendation.Formatting?
    /// What was set when Switch was clicked. If the user has since picked
    /// something else themselves, that wins and the switch is dropped.
    @ObservationIgnored private var speechBefore: SetupRecommendation.Speech?
    @ObservationIgnored private var formattingBefore: SetupRecommendation.Formatting?
    @ObservationIgnored private var watcher: Task<Void, Never>?

    func switchSpeech(_ s: SetupRecommendation.Speech, state: AppState) {
        let manager = ModelManager.shared
        if SetupApply.isReady(SetupApply.state(s, manager)) {
            SetupApply.apply(s, to: &state.settings); state.save(); return
        }
        pendingSpeech = s
        speechBefore = SetupApply.current(state.settings)
        SetupApply.download(s, manager)
        watch(state)
    }

    func switchFormatting(_ f: SetupRecommendation.Formatting, state: AppState) {
        let manager = ModelManager.shared
        if SetupApply.isReady(SetupApply.state(f, manager)) {
            SetupApply.apply(f, to: &state.settings); state.save(); return
        }
        pendingFormatting = f
        formattingBefore = SetupApply.current(state.settings)
        SetupApply.download(f, manager)
        watch(state)
    }

    func cancelSpeech() {
        if let s = pendingSpeech { SetupApply.cancel(s, ModelManager.shared) }
        pendingSpeech = nil
    }

    func cancelFormatting() {
        if let f = pendingFormatting { SetupApply.cancel(f, ModelManager.shared) }
        pendingFormatting = nil
    }

    /// Polls rather than observes: there's no view to hang `onChange` on
    /// once the pane is gone, and a download state changes a few times a
    /// second at most.
    private func watch(_ state: AppState) {
        guard watcher == nil else { return }
        watcher = Task { [weak self] in
            while let self, self.pendingSpeech != nil || self.pendingFormatting != nil {
                let manager = ModelManager.shared
                if let s = self.pendingSpeech {
                    let st = SetupApply.state(s, manager)
                    if SetupApply.current(state.settings) != self.speechBefore {
                        self.pendingSpeech = nil
                    } else if st == .ready {
                        SetupApply.apply(s, to: &state.settings); state.save(); self.pendingSpeech = nil
                    } else if Self.stopped(st) { self.pendingSpeech = nil }
                }
                if let f = self.pendingFormatting {
                    let st = SetupApply.state(f, manager)
                    if SetupApply.current(state.settings) != self.formattingBefore {
                        self.pendingFormatting = nil
                    } else if st == .ready {
                        SetupApply.apply(f, to: &state.settings); state.save(); self.pendingFormatting = nil
                    } else if Self.stopped(st) { self.pendingFormatting = nil }
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            self?.watcher = nil
        }
    }

    /// Failed, or cancelled from elsewhere (the model list's own button).
    private static func stopped(_ st: ModelDownloadState) -> Bool {
        switch st {
        case .failed, .notDownloaded, .partial: true
        default: false
        }
    }
}

// MARK: - Settings → Models card

/// "Recommended for this Mac": one row per thing that's actually wrong for
/// the user's languages or memory (`SetupRecommendation.speechIssue` /
/// `formattingIssue`), worded against what they have now, with the fix and
/// what it costs. A setup that merely differs from our pick gets no row.
/// Nothing downloads until Switch is clicked, and the setting flips only
/// once the model is ready (`SetupSwitcher`), so dictation never waits on a
/// download it didn't ask for. "Keep mine" hides it until the
/// recommendation itself changes.
struct SetupRecommendationSection: View {
    @Environment(AppState.self) private var state
    @State private var manager = ModelManager.shared
    @State private var switcher = SetupSwitcher.shared

    var body: some View {
        let settings = state.settings
        let rec = SetupApply.recommendation(for: settings)
        let currentSpeech: SetupRecommendation.Speech? = SetupApply.current(settings)   // nil on Cohere, a Debug choice
        let currentFormatting: SetupRecommendation.Formatting = SetupApply.current(settings)
        let (speechIssue, formattingIssue) = SetupApply.issues(settings, rec)
        if speechIssue != nil || formattingIssue != nil, settings.dismissedSetupRecommendation != rec.signature {
            Section {
                if let speechIssue, let currentSpeech {
                    let st = SetupApply.state(rec.speech, manager)
                    row(title: "Speech",
                        from: SetupApply.name(currentSpeech),
                        to: SetupApply.name(rec.speech),
                        reason: speechIssue,
                        cost: cost(download: SetupApply.isReady(st) ? 0 : SetupApply.sizeMB(rec.speech),
                                   ram: SetupApply.ramMB(rec.speech),
                                   extra: SetupApply.tradeOff(rec.speech)),
                        downloadState: st,
                        pending: switcher.pendingSpeech == rec.speech,
                        onSwitch: { switcher.switchSpeech(rec.speech, state: state) },
                        onCancel: { switcher.cancelSpeech() })
                }
                if let formattingIssue {
                    let st = SetupApply.state(rec.formatting, manager)
                    row(title: "Formatting",
                        from: SetupApply.name(currentFormatting),
                        to: SetupApply.name(rec.formatting),
                        reason: formattingIssue,
                        cost: cost(download: SetupApply.isReady(st) ? 0 : SetupApply.sizeMB(rec.formatting),
                                   ram: SetupApply.ramMB(rec.formatting), extra: nil),
                        downloadState: st,
                        pending: switcher.pendingFormatting == rec.formatting,
                        onSwitch: { switcher.switchFormatting(rec.formatting, state: state) },
                        onCancel: { switcher.cancelFormatting() })
                }
                HStack {
                    Spacer()
                    Button("Keep mine") {
                        state.settings.dismissedSetupRecommendation = rec.signature
                        state.save()
                    }
                    .help("Hides this until your languages or the recommendation change.")
                    if speechIssue != nil && formattingIssue != nil {
                        Button("Make both changes") {
                            switcher.switchSpeech(rec.speech, state: state)
                            switcher.switchFormatting(rec.formatting, state: state)
                        }
                    }
                }
            } header: {
                Text(SetupApply.languagesTitle(settings).map { "Recommended for \($0) on this Mac" } ?? "Recommended for this Mac")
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
            if pending {
                HStack(spacing: 6) {
                    ProgressView(value: SetupApply.progress(downloadState) ?? 0).frame(width: 70)
                    Button("Cancel", action: onCancel).controlSize(.small)
                }
            } else {
                Button("Switch", action: onSwitch)
                    .help(SetupApply.isReady(downloadState) ? "Switches now." : "Downloads it, then switches when it’s ready.")
            }
        }
        .padding(.vertical, 2)
    }
}
