import SwiftUI

/// How fast each model actually runs on this device (or another one on the
/// synced folder), from `performance.json`. Shared by Dictator's Settings →
/// Usage and Dictator Meetings' Settings → Performance, which read the same
/// file and, on one Mac, the same row.
///
/// Read through `PerformanceStore.snapshot()`, which suspends instead of
/// blocking: the file lives in the synced folder, and an iCloud-evicted copy
/// blocks its reader until it downloads.
struct PerformanceReportView: View {
    /// Shown above the figures; nothing at all is shown when there are none,
    /// unless `showsEmptyState`.
    var title: String = "Performance"
    /// Turns a dictation style's raw value into its name. Dictator passes its
    /// `DictationStyle` labels; Meetings has none of its own to name.
    var styleLabel: (String) -> String = { $0.capitalized }
    /// For a page that is nothing but this view: says there's nothing yet
    /// rather than rendering blank.
    var showsEmptyState = false

    @State private var snapshot: PerformanceSnapshot = .empty
    /// Built once per load, not per body pass: a report walks every sample.
    @State private var reports: [String: PerformanceReport] = [:]
    /// Devices with something to show — this one first, then most recent.
    @State private var deviceKeys: [String] = []
    @State private var selectedDevice: String = ""
    @State private var loaded = false

    private var shownKey: String {
        if deviceKeys.contains(selectedDevice) { return selectedDevice }
        return deviceKeys.first ?? ""
    }

    var body: some View {
        let keys = deviceKeys
        // A container that is always there, not a `Group`: a `Group` whose
        // only child is a false `if` is no view at all, and `.task` on it
        // would never run — the figures could never load.
        VStack(alignment: .leading, spacing: 0) {
            if let record = snapshot.devices[shownKey], let report = reports[shownKey] {
                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            if keys.count > 1 {
                                Picker("Device", selection: Binding(
                                    get: { shownKey }, set: { selectedDevice = $0 }
                                )) {
                                    ForEach(keys, id: \.self) { key in
                                        if let device = snapshot.devices[key] {
                                            Text(label(for: device, key: key)).tag(key)
                                        }
                                    }
                                }
                                .labelsHidden()
                                .fixedSize()
                            } else {
                                Text(label(for: record, key: shownKey))
                                    .font(.callout)
                            }
                            Spacer(minLength: 0)
                        }
                        .help("Figures are kept per device and never pooled: the same model runs at very different speeds on different hardware. Dictator and Dictator Meetings on one Mac add to the same figures. Every number is the median, then the 90th percentile, of the last \(PerformanceSeries.capacity) runs.")

                        if !report.llms.isEmpty {
                            LLMPerformanceCard(models: report.llms)
                        }
                        if !report.speech.isEmpty {
                            SpeechPerformanceCard(rows: report.speech)
                        }
                        if !report.dictation.isEmpty {
                            DictationPerformanceCard(rows: report.dictation, styleLabel: styleLabel)
                        }
                        if !report.meetingAudio.isEmpty {
                            MeetingAudioPerformanceCard(rows: report.meetingAudio)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if showsEmptyState && loaded {
                ContentUnavailableView("No figures yet", systemImage: "gauge.with.dots.needle.33percent")
                    .help("Speeds appear here once this Mac has transcribed or written notes for a meeting.")
            }
        }
        .task {
            let loadedSnapshot = await PerformanceStore.shared.snapshot()
            // Off the main actor: up to 300 samples a series, every series.
            let built = await Task.detached(priority: .userInitiated) {
                loadedSnapshot.devices
                    .mapValues { PerformanceReport(record: $0) }
                    .filter { !$0.value.isEmpty }
            }.value
            snapshot = loadedSnapshot
            reports = built
            deviceKeys = built.keys.sorted { lhs, rhs in
                if lhs == loadedSnapshot.thisDeviceKey { return true }
                if rhs == loadedSnapshot.thisDeviceKey { return false }
                return (loadedSnapshot.devices[lhs]?.lastUpdated ?? 0) > (loadedSnapshot.devices[rhs]?.lastUpdated ?? 0)
            }
            loaded = true
        }
    }

    private func label(for record: PerformanceDeviceRecord, key: String) -> String {
        let name = key == snapshot.thisDeviceKey
            ? (record.info.isMac ? "This Mac" : "This device")
            : record.info.deviceName
        return "\(name) · \(record.info.hardwareLabel)"
    }
}

// MARK: - Cards

private struct LLMPerformanceCard: View {
    let models: [PerformanceReport.LLMModel]
    @State private var expanded: Set<String> = []

    var body: some View {
        PerformanceCard(title: "Language models", systemImage: "cpu", tint: .teal) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    PerformanceHeader("Model")
                    PerformanceHeader("Runs").gridColumnAlignment(.trailing)
                    PerformanceHeader("Tok/s")
                        .gridColumnAlignment(.trailing)
                        .help("Decode speed once the first token is out, median and 90th percentile. Calls under \(PerformanceStats.minimumTokensForRate) tokens are left out. Apple's model doesn't report tokens.")
                    PerformanceHeader("First token")
                        .gridColumnAlignment(.trailing)
                        .help("Time to the first output token: prompt templating, tokenising and prefill. A model's own row counts dictation passes only; expand it for each kind. Chat rounds count only the part of the prompt not already cached.")
                    PerformanceHeader("Per call")
                        .gridColumnAlignment(.trailing)
                        .help("Whole call, from prompt to last token. A model's own row counts dictation passes only; expand it for each kind.")
                    PerformanceHeader("Load")
                        .gridColumnAlignment(.trailing)
                        .help("Loading the model from disk into memory, cold.")
                }
                ForEach(models) { model in
                    let isOpen = expanded.contains(model.id)
                    GridRow {
                        Button {
                            guard model.byKind.count > 1 else { return }
                            if isOpen { expanded.remove(model.id) } else { expanded.insert(model.id) }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8, weight: .bold))
                                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                                    .opacity(model.byKind.count > 1 ? 1 : 0)
                                Text(PerformanceNames.llm(model.total.model))
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        PerformanceCell(count: model.total.count)
                        PerformanceCell(model.reportsTokens ? model.total.tokensPerSecond : nil, style: .rate)
                        PerformanceCell(model.total.timeToFirstToken, style: .seconds)
                        PerformanceCell(model.total.seconds, style: .seconds)
                        PerformanceCell(model.load, style: .seconds)
                    }
                    .font(.system(size: 12))
                    if isOpen {
                        ForEach(model.byKind) { row in
                            GridRow {
                                Text(PerformanceNames.kind(row.kind ?? ""))
                                    .padding(.leading, 16)
                                    .foregroundStyle(.secondary)
                                PerformanceCell(count: row.count)
                                PerformanceCell(model.reportsTokens ? row.tokensPerSecond : nil, style: .rate)
                                PerformanceCell(row.timeToFirstToken, style: .seconds)
                                PerformanceCell(row.seconds, style: .seconds)
                                Text("")
                            }
                            .font(.system(size: 11))
                        }
                    }
                }
            }
        }
    }
}

private struct SpeechPerformanceCard: View {
    let rows: [PerformanceReport.SpeechRow]

    var body: some View {
        PerformanceCard(title: "Speech recognition", systemImage: "waveform", tint: .accentColor) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    PerformanceHeader("Model")
                    PerformanceHeader("Runs").gridColumnAlignment(.trailing)
                    PerformanceHeader("Transcribe")
                        .gridColumnAlignment(.trailing)
                        .help("Seconds to transcribe one dictation, after silence trimming.")
                    PerformanceHeader("RTF")
                        .gridColumnAlignment(.trailing)
                        .help("Real-time factor: seconds of work per second of audio. Lower is faster; 0.05 transcribes a minute in three seconds.")
                    PerformanceHeader("Load")
                        .gridColumnAlignment(.trailing)
                        .help("Loading the model into memory, cold.")
                }
                ForEach(rows) { row in
                    GridRow {
                        Text(PerformanceNames.speech(row.model, engine: row.engine)).lineLimit(1)
                        PerformanceCell(count: row.count)
                        PerformanceCell(row.seconds, style: .seconds)
                        PerformanceCell(row.realTimeFactor, style: .factor)
                        PerformanceCell(row.load, style: .seconds)
                    }
                    .font(.system(size: 12))
                }
            }
        }
    }
}

private struct DictationPerformanceCard: View {
    let rows: [PerformanceReport.DictationRow]
    let styleLabel: (String) -> String

    var body: some View {
        PerformanceCard(title: "Dictation", systemImage: "timer", tint: .orange) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    PerformanceHeader("Models")
                    PerformanceHeader("Style")
                    PerformanceHeader("Runs").gridColumnAlignment(.trailing)
                    PerformanceHeader("Release to text")
                        .gridColumnAlignment(.trailing)
                        .help("From letting go of the hotkey (or the record button) to the text arriving. Dictations that had to load a model first are left out.")
                }
                ForEach(rows) { row in
                    GridRow {
                        Text(PerformanceNames.pairing(llm: row.llm, speech: row.speech)).lineLimit(1)
                        Text(styleLabel(row.style)).foregroundStyle(.secondary)
                        PerformanceCell(count: row.count)
                        PerformanceCell(row.seconds, style: .seconds)
                    }
                    .font(.system(size: 12))
                }
            }
        }
    }
}

private struct MeetingAudioPerformanceCard: View {
    let rows: [PerformanceReport.MeetingAudioRow]

    var body: some View {
        PerformanceCard(title: "Meetings", systemImage: "person.2.wave.2", tint: .indigo) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    PerformanceHeader("Model")
                    PerformanceHeader("Runs").gridColumnAlignment(.trailing)
                    PerformanceHeader("Audio")
                        .gridColumnAlignment(.trailing)
                        .help("Audio the model worked through per run. Live transcription is counted once per meeting, all its chunks together, and re-reads a little speech either side of each phrase, so it runs longer than the meeting; after the call, once per track.")
                    PerformanceHeader("Time")
                        .gridColumnAlignment(.trailing)
                        .help("Seconds of work per run, model loading left out.")
                    PerformanceHeader("RTF")
                        .gridColumnAlignment(.trailing)
                        .help("Real-time factor: seconds of work per second of audio. Lower is faster; 0.02 gets through an hour in 72 seconds.")
                }
                ForEach(rows) { row in
                    GridRow {
                        Text(PerformanceNames.meetingAudio(row)).lineLimit(1)
                        PerformanceCell(count: row.count)
                        PerformanceCell(row.audio, style: .duration)
                        PerformanceCell(row.seconds, style: .seconds)
                        PerformanceCell(row.realTimeFactor, style: .factor)
                    }
                    .font(.system(size: 12))
                }
            }
        }
    }
}

// MARK: - Pieces

private struct PerformanceCard<Content: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
            }
            .foregroundStyle(tint)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(0.18), lineWidth: 1))
    }
}

private struct PerformanceHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .textCase(.uppercase)
            .tracking(0.5)
            .foregroundStyle(.secondary)
    }
}

/// "0.42 · 0.91 s": median, then p90 in secondary — or just the median below
/// five samples, where a p90 would be one or two runs.
private struct PerformanceCell: View {
    enum Style { case seconds, rate, factor, duration }

    private let summary: PerformanceSummary?
    private let style: Style
    private let count: Int?

    init(_ summary: PerformanceSummary?, style: Style) {
        self.summary = summary
        self.style = style
        self.count = nil
    }

    init(count: Int) {
        self.summary = nil
        self.style = .seconds
        self.count = count
    }

    var body: some View {
        Group {
            if let count {
                Text(count.formatted())
            } else if let summary {
                HStack(spacing: 4) {
                    Text(format(summary.median))
                    if let p90 = summary.p90 {
                        Text("· \(format(p90))").foregroundStyle(.secondary)
                    }
                    if style == .seconds { Text("s").foregroundStyle(.secondary) }
                }
                .help(summary.p90 == nil
                      ? "Median of \(summary.count)"
                      : "Median and 90th percentile of \(summary.count)")
            } else {
                Text("—").foregroundStyle(.tertiary)
            }
        }
        .monospacedDigit()
        .gridColumnAlignment(.trailing)
    }

    private func format(_ value: Double) -> String {
        switch style {
        case .seconds:
            if value < 1 { return String(format: "%.2f", value) }
            if value < 10 { return String(format: "%.1f", value) }
            return String(format: "%.0f", value)
        case .rate:
            return String(format: "%.0f", value)
        case .factor:
            return value < 0.1 ? String(format: "%.3f", value) : String(format: "%.2f", value)
        case .duration:
            let minutes = Int((value / 60).rounded())
            if value < 90 { return "\(Int(value.rounded()))s" }
            if minutes < 60 { return "\(minutes)m" }
            return "\(minutes / 60)h \(minutes % 60)m"
        }
    }
}

/// Display names for the ids in the file. Falls back to a readable form of
/// the raw id: another Mac may run a model this build's catalog doesn't know.
private enum PerformanceNames {
    static func llm(_ id: String) -> String {
        if id == PerformanceModel.apple { return "Apple Foundation Models" }
        if id == PerformanceModel.none { return "No LLM" }
        if let model = ModelCatalog.llm(id: id) { return model.displayName }
        if let service = PerformanceModel.cloudService(of: id) {
            // "Claude Sonnet 5 (Anthropic)": the model's own id, minus the
            // service prefix and any OpenRouter org.
            let model = id.dropFirst(service.count + 1).split(separator: "/").last.map(String.init) ?? id
            let label = ["openai": "OpenAI", "openrouter": "OpenRouter", "anthropic": "Anthropic",
                         "custom": "custom"][service] ?? service
            return "\(model) (\(label))"
        }
        return id.split(separator: "/").last.map(String.init) ?? id
    }

    static func speech(_ id: String, engine: String = "") -> String {
        if let m = ModelCatalog.parakeet(id: id) { return m.displayName }
        if let m = ModelCatalog.whisper(id: id) { return m.displayName }
        if let m = ModelCatalog.cohere(id: id) { return m.displayName }
        return id
    }

    static func pairing(llm: String, speech: String) -> String {
        let speechName = self.speech(speech)
        return llm == PerformanceModel.none ? speechName : "\(self.llm(llm)) + \(speechName)"
    }

    static func kind(_ kind: String) -> String { PerformanceKindLabel.label(kind) }

    static func meetingAudio(_ row: PerformanceReport.MeetingAudioRow) -> String {
        if row.category == PerformanceCategory.diarization {
            let name = ModelCatalog.diarization(id: row.model)?.displayName ?? row.model
            return "Speakers: \(name)"
        }
        return "\(speech(row.model)) · \(PerformanceKindLabel.meetingPhase(row.phase))"
    }
}
