import SwiftUI

/// Settings → Usage → Performance: how fast each model actually runs on this
/// Mac (or another one on the synced folder), from `performance.json`.
///
/// Read through `PerformanceStore.snapshot()`, which suspends instead of
/// blocking: the file lives in the synced folder, and an iCloud-evicted copy
/// blocks its reader until it downloads.
struct PerformanceSection: View {
    @State private var snapshot: PerformanceSnapshot = .empty
    /// Built once per load, not per body pass: a report walks every sample.
    @State private var reports: [String: PerformanceReport] = [:]
    /// Devices with something to show — this Mac first, then most recent.
    @State private var deviceKeys: [String] = []
    @State private var selectedDevice: String = ""

    private var shownKey: String {
        if deviceKeys.contains(selectedDevice) { return selectedDevice }
        return deviceKeys.first ?? ""
    }

    var body: some View {
        let keys = deviceKeys
        Group {
            if let record = snapshot.devices[shownKey], let report = reports[shownKey] {
                AboutSection(title: "Performance") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            if keys.count > 1 {
                                Picker("Mac", selection: Binding(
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
                        .help("Figures are kept per Mac and never pooled: the same model runs at very different speeds on different chips. Every number is the median, then the 90th percentile, of the last \(PerformanceSeries.capacity) runs.")

                        if !report.llms.isEmpty {
                            LLMPerformanceCard(models: report.llms)
                        }
                        if !report.speech.isEmpty {
                            SpeechPerformanceCard(rows: report.speech)
                        }
                        if !report.dictation.isEmpty {
                            DictationPerformanceCard(rows: report.dictation)
                        }
                    }
                }
            }
        }
        .task {
            let loaded = await PerformanceStore.shared.snapshot()
            // Off the main actor: up to 300 samples a series, every series.
            let built = await Task.detached(priority: .userInitiated) {
                loaded.devices
                    .mapValues { PerformanceReport(record: $0) }
                    .filter { !$0.value.isEmpty }
            }.value
            snapshot = loaded
            reports = built
            deviceKeys = built.keys.sorted { lhs, rhs in
                if lhs == loaded.thisDeviceKey { return true }
                if rhs == loaded.thisDeviceKey { return false }
                return (loaded.devices[lhs]?.lastUpdated ?? 0) > (loaded.devices[rhs]?.lastUpdated ?? 0)
            }
        }
    }

    private func label(for record: PerformanceDeviceRecord, key: String) -> String {
        let name = key == snapshot.thisDeviceKey ? "This Mac" : record.info.deviceName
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

    var body: some View {
        PerformanceCard(title: "Dictation", systemImage: "timer", tint: .orange) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                GridRow {
                    PerformanceHeader("Models")
                    PerformanceHeader("Style")
                    PerformanceHeader("Runs").gridColumnAlignment(.trailing)
                    PerformanceHeader("Release to text")
                        .gridColumnAlignment(.trailing)
                        .help("From letting go of the hotkey to the text arriving. Dictations that had to load a model first are left out.")
                }
                ForEach(rows) { row in
                    GridRow {
                        Text(PerformanceNames.pairing(llm: row.llm, speech: row.speech)).lineLimit(1)
                        Text(PerformanceNames.style(row.style)).foregroundStyle(.secondary)
                        PerformanceCell(count: row.count)
                        PerformanceCell(row.seconds, style: .seconds)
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
    enum Style { case seconds, rate, factor }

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

    static func kind(_ kind: String) -> String {
        switch kind {
        case "format": return "Clean"
        case "polish": return "Polish"
        case "messages": return "Messages"
        case "custom": return "Custom"
        case "translate": return "Translate"
        case PerformanceLLMKind.paragraphs: return "Paragraphs"
        case PerformanceLLMKind.assistant: return "Assistant"
        case PerformanceLLMKind.compaction: return "Compaction"
        case PerformanceLLMKind.chat: return "Chat round"
        case PerformanceLLMKind.vision: return "Screen reading"
        case PerformanceLLMKind.meetings: return "Meetings"
        case PerformanceLLMKind.pass: return "Other pass"
        case PerformanceLLMKind.complete: return "Other"
        default: return kind.capitalized
        }
    }

    static func style(_ raw: String) -> String {
        DictationStyle(rawValue: raw)?.label ?? raw.capitalized
    }
}
