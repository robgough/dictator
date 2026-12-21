import SwiftUI
import AppKit

/// Usage — what the user has actually done with the app, as opposed to what the
/// app is (which is About's job).
///
/// Split out of `AboutPane` once the stats grew past half that file: two kinds
/// of content had ended up on one page, and someone opening About to check a
/// version number had to scroll past a fortnight of activity to reach it.
struct UsagePane: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                AboutStats()
                PerformanceSection()
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct AboutStats: View {
    @State private var stats: UsageStats = .zero
    @State private var thisDeviceStats: UsageStats = .zero
    @State private var deviceCount: Int = 0
    @State private var currentStreak: Int = 0
    @State private var bestStreak: Int = 0
    @State private var dailyCounts: [String: Int] = [:]

    var body: some View {
        AboutSection(title: "Your usage") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    StatsCard(
                        title: "Dictation",
                        systemImage: "waveform",
                        tint: .accentColor,
                        primaryValue: stats.dictationCount,
                        primaryLabel: stats.dictationCount == 1 ? "transcription" : "transcriptions",
                        averageValue: stats.averageDictationWords,
                        averageLabel: "avg words per transcription",
                        wordsIn: stats.dictationWordsIn,
                        wordsInLabel: "words spoken",
                        wordsOut: stats.dictationWordsOut,
                        wordsOutLabel: "words delivered"
                    )
                    StatsCard(
                        title: "Assistant",
                        systemImage: "wand.and.stars",
                        tint: .purple,
                        primaryValue: stats.assistantCount,
                        primaryLabel: stats.assistantCount == 1 ? "turn" : "turns",
                        averageValue: stats.averageAssistantInstructionWords,
                        averageLabel: "avg words per instruction",
                        wordsIn: stats.assistantWordsIn,
                        wordsInLabel: "instruction words",
                        wordsOut: stats.assistantWordsOut,
                        wordsOutLabel: "reply words"
                    )
                }
                if stats.dictationCount > 0 {
                    HabitCard(
                        currentStreak: currentStreak,
                        bestStreak: bestStreak,
                        wordsPerMinute: stats.wordsPerMinute,
                        dailyCounts: dailyCounts
                    )
                }
                if stats.llmTokensIn + stats.llmTokensOut > 0 {
                    LLMTokenCard(
                        allTokensIn: stats.llmTokensIn,
                        allTokensOut: stats.llmTokensOut,
                        thisTokensIn: thisDeviceStats.llmTokensIn,
                        thisTokensOut: thisDeviceStats.llmTokensOut,
                        // This Mac's, never the pooled figure: generation speed
                        // describes the machine and the model, so averaging it
                        // with another Mac's would describe neither.
                        tokensPerSecond: thisDeviceStats.llmTokensPerSecond,
                        showsPerDevice: deviceCount > 1
                    )
                }
                // One line, whatever the device count: the "how do I pool
                // totals across Macs?" answer lives in General → Synced folder.
                Text("Counted on-device. No telemetry.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            UsageStatsStore.shared.reload()
            stats = UsageStatsStore.shared.totals
            thisDeviceStats = UsageStatsStore.shared.thisDeviceStats
            deviceCount = UsageStatsStore.shared.deviceCount
            currentStreak = UsageStatsStore.shared.currentStreak
            bestStreak = UsageStatsStore.shared.bestStreak
            dailyCounts = UsageStatsStore.shared.dailyCounts
        }
    }
}

/// Streak, speaking rate, and the last year's activity.
///
/// Sits below the two flow cards because it cuts across them in a different
/// way: those answer "how much have I done", this answers "how is this going".
/// Orange so it reads as a third category next to the accent and purple cards
/// rather than an extension of either.
private struct HabitCard: View {
    let currentStreak: Int
    let bestStreak: Int
    let wordsPerMinute: Int?
    let dailyCounts: [String: Int]

    private var tint: Color { .orange }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "flame")
                    .font(.system(size: 11, weight: .semibold))
                Text("Habit")
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
            }
            .foregroundStyle(tint)

            HStack(alignment: .lastTextBaseline, spacing: 18) {
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text("\(currentStreak)")
                        .font(.system(size: 30, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(currentStreak == 1 ? "day streak" : "day streak")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 4) {
                    StatLine(value: "\(bestStreak)", label: bestStreak == 1 ? "day best" : "day best")
                    if let wordsPerMinute {
                        StatLine(value: "\(wordsPerMinute)", label: "words a minute spoken")
                    }
                }
            }

            YearHeatMap(dailyCounts: dailyCounts, tint: tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(tint.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        )
    }
}

/// The last year as a contribution graph: one column per week, oldest on the
/// left, one row per weekday, each square a day shaded by how many dictations
/// it saw. The shape people already know how to read from GitHub.
///
/// Calendar-aligned rather than a plain run of days, so a row is always the
/// same weekday and month labels can sit over the week each month starts in.
/// Days before the first one on record are drawn as blank outlines rather
/// than as zero: "you hadn't started yet" and "you didn't dictate" are
/// different facts, and a new install should look like a year waiting to be
/// filled in, not a year of failure.
private struct YearHeatMap: View {
    let dailyCounts: [String: Int]
    let tint: Color

    /// Fifty-three columns covers every day of the last 365 whatever weekday
    /// today is.
    private static let weekCount = 53
    private static let gap: CGFloat = 3
    private static let weekdayLabelWidth: CGFloat = 28
    private static let monthLabelHeight: CGFloat = 14

    @State private var width: CGFloat = 0

    private enum Cell {
        case future
        case beforeFirstDay(Date)
        case day(Date, count: Int)
    }

    private struct Grid {
        /// `columns[week][row]`, row 0 being the calendar's first weekday.
        var columns: [[Cell]]
        /// The date in row 0 of each column, for the month labels.
        var weekStarts: [Date]
        /// The weekday number (1 = Sunday) of each row.
        var rowWeekdays: [Int]
        /// Quartile cut points over the window's active days.
        var thresholds: (Int, Int, Int)
        var uniform: Bool
    }

    private var grid: Grid {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let todayKey = UsageStatsStore.dayKey(for: today)
        let firstKey = dailyCounts.filter { $0.value > 0 }.keys.min()
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let origin = calendar.date(byAdding: .weekOfYear, value: -(Self.weekCount - 1), to: thisWeek) ?? thisWeek

        var columns: [[Cell]] = []
        var weekStarts: [Date] = []
        var active: [Int] = []
        for week in 0..<Self.weekCount {
            var column: [Cell] = []
            for row in 0..<7 {
                guard let date = calendar.date(byAdding: .day, value: week * 7 + row, to: origin) else {
                    column.append(.future)
                    continue
                }
                if row == 0 { weekStarts.append(date) }
                let key = UsageStatsStore.dayKey(for: date)
                if key > todayKey {
                    column.append(.future)
                } else if let firstKey, key >= firstKey {
                    let count = dailyCounts[key] ?? 0
                    if count > 0 { active.append(count) }
                    column.append(.day(date, count: count))
                } else {
                    column.append(.beforeFirstDay(date))
                }
            }
            columns.append(column)
        }

        let first = calendar.firstWeekday
        let rowWeekdays = (0..<7).map { (first - 1 + $0) % 7 + 1 }

        // Quartiles of the days that had any use, not fractions of the peak:
        // one marathon day would otherwise push every ordinary day into the
        // palest shade.
        let sorted = active.sorted()
        let thresholds: (Int, Int, Int)
        if sorted.isEmpty {
            thresholds = (0, 0, 0)
        } else {
            func at(_ q: Double) -> Int { sorted[min(sorted.count - 1, Int(Double(sorted.count) * q))] }
            thresholds = (at(0.25), at(0.5), at(0.75))
        }
        let uniform = sorted.first == sorted.last
        return Grid(columns: columns, weekStarts: weekStarts, rowWeekdays: rowWeekdays,
                    thresholds: thresholds, uniform: uniform)
    }

    /// Squares grow to fill the card, so the year spans the pane at any
    /// window width instead of huddling at the left.
    private var cell: CGFloat {
        let available = width - Self.weekdayLabelWidth - Self.gap * CGFloat(Self.weekCount - 1)
        return min(18, max(5, available / CGFloat(Self.weekCount)))
    }

    var body: some View {
        let grid = self.grid
        let cell = self.cell
        let step = cell + Self.gap
        VStack(alignment: .leading, spacing: 4) {
            monthLabels(grid, step: step)
                .frame(height: Self.monthLabelHeight)
                .padding(.leading, Self.weekdayLabelWidth)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: Self.gap) {
                    ForEach(0..<7, id: \.self) { row in
                        Text(weekdayLabel(grid.rowWeekdays[row]))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(width: Self.weekdayLabelWidth, height: cell, alignment: .leading)
                    }
                }
                HStack(alignment: .top, spacing: Self.gap) {
                    ForEach(0..<grid.columns.count, id: \.self) { week in
                        VStack(spacing: Self.gap) {
                            ForEach(0..<7, id: \.self) { row in
                                square(grid.columns[week][row], grid: grid, size: cell)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .opacity(width > 0 ? 1 : 0)
    }

    @ViewBuilder
    private func square(_ cell: Cell, grid: Grid, size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: max(1.5, size * 0.22), style: .continuous)
        switch cell {
        case .future:
            Color.clear.frame(width: size, height: size)
        case .beforeFirstDay(let date):
            shape
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
                .frame(width: size, height: size)
                .help("\(Self.dateLabel(date)): nothing recorded yet")
        case .day(let date, let count):
            shape
                .fill(fill(count: count, grid: grid))
                .frame(width: size, height: size)
                .help(Self.countLabel(date: date, count: count))
        }
    }

    /// Four shades plus an unused-day grey. Discrete steps rather than a
    /// continuous ramp: a gradient across hundreds of tiny squares reads as
    /// noise, while a few levels compare at a glance.
    private func fill(count: Int, grid: Grid) -> Color {
        guard count > 0 else { return Color.primary.opacity(0.08) }
        if grid.uniform { return tint.opacity(0.75) }
        let (q1, q2, q3) = grid.thresholds
        if count > q3 { return tint }
        if count > q2 { return tint.opacity(0.75) }
        if count > q1 { return tint.opacity(0.52) }
        return tint.opacity(0.3)
    }

    /// A month's name over the first week that has its 1st in it — the week a
    /// reader would look for it in. The leftmost column only gets one if the
    /// next label is far enough away not to collide with it.
    private func monthLabels(_ grid: Grid, step: CGFloat) -> some View {
        let calendar = Calendar.current
        var marks: [(week: Int, name: String)] = []
        for (week, start) in grid.weekStarts.enumerated() {
            let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
            let month = calendar.component(.month, from: end)
            let startsHere = calendar.component(.day, from: end) <= 7
            if startsHere || week == 0 {
                marks.append((week, calendar.shortMonthSymbols[month - 1]))
            }
        }
        if marks.count > 1, marks[1].week - marks[0].week < 3, marks[0].week == 0 {
            marks.removeFirst()
        }
        return ZStack(alignment: .topLeading) {
            ForEach(marks, id: \.week) { mark in
                Text(mark.name)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .offset(x: CGFloat(mark.week) * step)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// Monday, Wednesday and Friday only, whichever day the calendar's week
    /// starts on: labelling every row crowds the column.
    private func weekdayLabel(_ weekday: Int) -> String {
        guard [2, 4, 6].contains(weekday) else { return "" }
        return Calendar.current.shortWeekdaySymbols[weekday - 1]
    }

    private static func dateLabel(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
    }

    private static func countLabel(date: Date, count: Int) -> String {
        let date = dateLabel(date)
        if count == 0 { return "\(date): nothing" }
        return "\(date): \(count.formatted()) \(count == 1 ? "dictation" : "dictations")"
    }
}

private struct StatsCard: View {
    let title: String
    let systemImage: String
    let tint: Color
    let primaryValue: Int
    let primaryLabel: String
    let averageValue: Int?
    let averageLabel: String
    let wordsIn: Int
    let wordsInLabel: String
    let wordsOut: Int
    let wordsOutLabel: String

    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f
    }()

    private static func formatted(_ value: Int) -> String {
        formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Heading: small icon + title in the card's accent colour
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
            }
            .foregroundStyle(tint)

            // Featured count + its label
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(Self.formatted(primaryValue))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(primaryLabel)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            // Supporting rows. Average only renders once the user has
            // at least one record on this side — empty divisions read
            // as 0 which would be misleading.
            VStack(alignment: .leading, spacing: 4) {
                if let avg = averageValue {
                    StatLine(value: "\(Self.formatted(avg))", label: averageLabel)
                }
                StatLine(value: Self.formatted(wordsIn), label: wordsInLabel)
                StatLine(value: Self.formatted(wordsOut), label: wordsOutLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(tint.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        )
    }
}

private struct StatLine: View {
    let value: String
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// Combined LLM token total — sits below the two main flow cards.
/// Cross-cuts both dictation cleanup passes and assistant turns, so
/// it doesn't belong inside either flow card. Teal so it reads as
/// related-but-different from the accent + purple above.
///
/// Two layouts:
///   - **Single-device** (`showsPerDevice` false): one featured
///     count with the input/output split underneath.
///   - **Multi-device** (`showsPerDevice` true): two columns side by
///     side comparing this device against all devices. Surfaces only
///     when more than one device has contributed — a one-device
///     install has no comparison to draw and would just look noisy.
private struct LLMTokenCard: View {
    let allTokensIn: Int
    let allTokensOut: Int
    let thisTokensIn: Int
    let thisTokensOut: Int
    let tokensPerSecond: Int?
    let showsPerDevice: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                    .font(.system(size: 11, weight: .semibold))
                Text("Local LLM")
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.6)
                Spacer(minLength: 0)
                Text("tokens generated on-device")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.teal)

            if showsPerDevice {
                HStack(alignment: .top, spacing: 24) {
                    LLMTokenColumn(
                        caption: "This device",
                        tokensIn: thisTokensIn,
                        tokensOut: thisTokensOut
                    )
                    LLMTokenColumn(
                        caption: "All devices",
                        tokensIn: allTokensIn,
                        tokensOut: allTokensOut
                    )
                }
            } else {
                LLMTokenColumn(
                    caption: nil,
                    tokensIn: allTokensIn,
                    tokensOut: allTokensOut
                )
            }

            if let tokensPerSecond {
                Text(showsPerDevice
                     ? "About \(tokensPerSecond.formatted()) tokens a second on this Mac."
                     : "About \(tokensPerSecond.formatted()) tokens a second.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.teal.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.teal.opacity(0.18), lineWidth: 1)
        )
    }
}

private struct LLMTokenColumn: View {
    let caption: String?
    let tokensIn: Int
    let tokensOut: Int

    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        return f
    }()

    private static func formatted(_ value: Int) -> String {
        formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption {
                Text(caption)
                    .font(.system(size: 10, weight: .semibold))
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
            }
            Text(Self.formatted(tokensIn + tokensOut))
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 12) {
                StatLine(value: Self.formatted(tokensIn), label: "in")
                StatLine(value: Self.formatted(tokensOut), label: "out")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
