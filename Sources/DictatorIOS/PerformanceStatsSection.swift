import SwiftUI

/// Stats → Performance: how fast transcription, Tidy and a whole dictation run
/// on this device. This device only — the shared folder may hold a Mac's
/// figures too, and those belong on the Mac's own Settings → Usage.
///
/// Read through `PerformanceStore.snapshot()`, which suspends rather than
/// blocks: with a shared folder connected the file can be an iCloud placeholder
/// that downloads on first read.
struct PerformanceStatsSection: View {
    /// Loaded by `StatsView` (see `load()`): a `.task` here would hang off a
    /// section that doesn't exist until the report does, and never run.
    let report: PerformanceReport?

    var body: some View {
        Group {
            if let report, !report.isEmpty {
                Section("Performance") {
                    ForEach(report.speech) { row in
                        PerformanceStatRow(
                            title: ModelStatusSheet.displayName(for: row.model),
                            systemImage: "waveform",
                            primary: row.seconds.map { "\(Self.seconds($0)) s" },
                            secondary: row.realTimeFactor.map { "RTF \(Self.factor($0.median))" },
                            count: row.count)
                    }
                    ForEach(report.llms) { model in
                        ForEach(model.byKind) { row in
                            PerformanceStatRow(
                                title: PerformanceKindLabel.label(row.kind ?? ""),
                                systemImage: "sparkles",
                                primary: row.seconds.map { "\(Self.seconds($0)) s" },
                                secondary: nil,
                                count: row.count)
                        }
                    }
                    ForEach(report.dictation) { row in
                        PerformanceStatRow(
                            title: row.style == PerformanceLLMKind.tidy ? "Dictation with Tidy" : "Dictation",
                            systemImage: "timer",
                            primary: row.seconds.map { "\(Self.seconds($0)) s" },
                            secondary: nil,
                            count: row.count)
                    }
                }
            }
        }
    }

    /// This device's report, or nil when it has no figures yet.
    static func load() async -> PerformanceReport? {
        let snapshot = await PerformanceStore.shared.snapshot()
        guard let mine = snapshot.devices[snapshot.thisDeviceKey] else { return nil }
        return await Task.detached(priority: .userInitiated) { PerformanceReport(record: mine) }.value
    }

    /// "0.42 · 0.91": median, then the 90th percentile once there are enough.
    static func seconds(_ summary: PerformanceSummary) -> String {
        guard let p90 = summary.p90 else { return format(summary.median) }
        return "\(format(summary.median)) · \(format(p90))"
    }

    private static func format(_ value: Double) -> String {
        if value < 1 { return String(format: "%.2f", value) }
        if value < 10 { return String(format: "%.1f", value) }
        return String(format: "%.0f", value)
    }

    static func factor(_ value: Double) -> String {
        value < 0.1 ? String(format: "%.3f", value) : String(format: "%.2f", value)
    }
}

private struct PerformanceStatRow: View {
    let title: String
    let systemImage: String
    let primary: String?
    let secondary: String?
    let count: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Label(title, systemImage: systemImage)
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(primary ?? "—")
                    .monospacedDigit()
                Text([secondary, "\(count.formatted()) runs"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}
