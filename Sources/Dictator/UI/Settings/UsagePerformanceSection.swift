import SwiftUI

/// Settings → Usage → Performance. The figures and their layout are the
/// shared `PerformanceReportView` (Dictator Meetings shows the same one);
/// this only supplies Dictator's style names.
struct PerformanceSection: View {
    var body: some View {
        PerformanceReportView(title: "Performance",
                              styleLabel: { DictationStyle(rawValue: $0)?.label ?? $0.capitalized })
    }
}
