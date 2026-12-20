import SwiftUI

// Motion shared by every HUD style (island, small island, pill, mini) and the
// journal capture bar.
//
// One rule runs through all of it, learned from the reveal-time stall in
// dictator-stall-sample.txt: animate only what the layer can animate on its
// own — opacity, offset, scale — or draw it in a `Canvas`. No repeating
// `.symbolEffect`, no animated shadow radius, no blur: each of those renders
// through an offscreen surface, and allocating one during the reveal blocked
// the main thread for seconds.

/// What a "working" pipeline stage shows: its glyph, its name (a short one for
/// the mini badge) and its colour. One table for every style, so the island,
/// the pill and the badge can't drift apart.
struct HUDStage: Equatable {
    let icon: String
    let title: String
    let shortTitle: String
    let accent: Color

    init(_ icon: String, _ title: String, short: String? = nil, _ accent: Color) {
        self.icon = icon
        self.title = title
        self.shortTitle = short ?? title
        self.accent = accent
    }

    /// The stage for a working state; nil for the states that aren't one
    /// (listening, warming up, done, failed, idle).
    static func of(_ state: PipelineState) -> HUDStage? {
        switch state {
        case .capturingSelection: HUDStage("selection.pin.in.out", "Reading selection", short: "Selection", .hudIndigo)
        case .loadingModel(.speech): HUDStage("memorychip", "Loading speech model", short: "Loading model", .brandBlue)
        case .loadingModel(.language): HUDStage("memorychip", "Loading AI model", short: "Loading model", .hudPurple)
        case .transcribing: HUDStage("waveform.badge.magnifyingglass", "Transcribing", .brandBlue)
        case .readingScreen(.spellings): HUDStage("textformat.abc.dottedunderline", "Checking spellings", short: "Spellings", .hudIndigo)
        case .readingScreen(.content): HUDStage("eye", "Reading screen", short: "Screen", .hudIndigo)
        case .formatting: HUDStage("sparkles", "Formatting", .hudPurple)
        case .fixingGrammar: HUDStage("text.badge.checkmark", "Polishing", .hudPink)
        case .restructuring: HUDStage("list.bullet.indent", "Paragraphs", .hudTeal)
        case .translating: HUDStage("globe", "Translating", .hudTeal)
        case .assisting: HUDStage("wand.and.stars", "Thinking", .hudIndigo)
        case .compacting: HUDStage("archivebox", "Summarising earlier turns", short: "Summarising", .hudIndigo)
        case .idle, .warmingUp, .recording, .done, .failed: nil
        }
    }
}

/// The "working" indicator that replaced the system spinner: a few rounded
/// bars rolling through a wave, in the stage's colour. It's the recording
/// meter's shape at rest, so releasing the hotkey reads as the meter settling
/// into thought rather than being swapped for a generic spinner.
///
/// Drawn in a `Canvas` on a `TimelineView` capped at 30 fps. `paused` stops
/// the timeline: the HUD keeps its last stage mounted at zero opacity after a
/// cancel, and an unpaused timeline would redraw an invisible view forever.
/// Under Reduce Motion the bars hold a still wave.
struct WorkingWave: View {
    var tint: Color
    var bars: Int = 5
    var height: CGFloat = 16
    var barWidth: CGFloat = 3
    var gap: CGFloat = 2.5
    var paused: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused || reduceMotion)) { timeline in
            let t = reduceMotion ? 0.35 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let midY = size.height / 2
                for (i, level) in Self.levels(at: t, bars: bars).enumerated() {
                    let h = max(barWidth, CGFloat(level) * size.height)
                    let rect = CGRect(x: CGFloat(i) * (barWidth + gap), y: midY - h / 2, width: barWidth, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2),
                             with: .color(tint.opacity(0.4 + 0.6 * level)))
                }
            }
        }
        .frame(width: CGFloat(bars) * barWidth + CGFloat(bars - 1) * gap, height: height)
        .accessibilityHidden(true)
    }

    /// Bar heights (0…1) at time `t`: a wave travelling left to right about
    /// once a second, sharpened so one or two bars crest while the rest rest
    /// low — a pulse moving through, not a uniform wobble.
    static func levels(at t: TimeInterval, bars: Int) -> [Double] {
        (0..<bars).map { i in
            let phase = 2 * Double.pi * (t * 1.15) - Double(i) * 0.75
            let crest = pow((sin(phase) + 1) / 2, 2.2)
            return 0.22 + 0.78 * crest
        }
    }
}

/// Text that inks in left to right when it appears — the delivered result,
/// arriving rather than snapping. The reveal runs once, about 0.45 s whatever
/// the length, with a soft leading edge (the newest few characters still
/// fading up). The unrevealed tail is laid out but clear, so the line never
/// re-wraps or shifts while it draws, and truncation behaves as it would for
/// the finished text. Reduce Motion shows it at once.
struct InkReveal: View {
    let text: String
    var duration: TimeInterval = 0.45

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the current reveal began; nil once it has finished, at which point
    /// the view is plain text and no timeline runs.
    @State private var start: Date?
    @State private var revealed = false

    /// Characters still fading at the leading edge.
    private static let edge = 8

    var body: some View {
        Group {
            if reduceMotion || revealed {
                Text(text)
            } else if let start {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
                    Self.frame(text, progress: timeline.date.timeIntervalSince(start) / duration)
                }
            } else {
                Self.frame(text, progress: 0)
            }
        }
        .accessibilityLabel(text)
        .task(id: text) {
            guard !reduceMotion else { return }
            revealed = false
            start = Date()
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            revealed = true
            start = nil
        }
    }

    /// The text at `progress` (0…1, eased): revealed characters solid, the
    /// leading edge graded, the rest laid out but clear.
    static func frame(_ text: String, progress: Double) -> Text {
        let p = min(1, max(0, progress))
        guard p < 1 else { return Text(text) }
        let chars = Array(text)
        let eased = 1 - pow(1 - p, 3)
        let head = eased * Double(chars.count + edge)
        var out = Text("")
        var i = 0
        while i < chars.count {
            let alpha = min(1, max(0, (head - Double(i)) / Double(edge)))
            // Runs of equal alpha go out as one Text, so a long result is a
            // handful of segments rather than one per character.
            var j = i + 1
            while j < chars.count, min(1, max(0, (head - Double(j)) / Double(edge))) == alpha { j += 1 }
            let run = String(chars[i..<j])
            out = Text("\(out)\(Text(run).foregroundStyle(.primary.opacity(alpha)))")
            i = j
        }
        return out
    }
}

extension View {
    /// Springs a view in from a smaller scale when it appears — the done tick.
    /// Scale and opacity only, so it animates on the layer.
    func popIn() -> some View { modifier(PopIn()) }
}

private struct PopIn: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduceMotion ? 1 : 0.45)
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.55)) { shown = true }
            }
    }
}

/// A stage's title, which rolls rather than snaps when the stage changes:
/// the old name lifts out as the new one rises in. Both overlap in one slot,
/// so the row never grows a second line mid-change.
struct RollingTitle: View {
    let text: String

    var body: some View {
        ZStack(alignment: .leading) {
            Text(text)
                .id(text)
                .transition(.asymmetric(
                    insertion: .offset(y: 7).combined(with: .opacity),
                    removal: .offset(y: -7).combined(with: .opacity)
                ))
        }
    }
}

/// A stage's glyph, cross-fading with a little scale when it changes.
struct StageGlyph: View {
    let name: String
    let accent: Color
    let size: CGFloat

    var body: some View {
        ZStack {
            Image(systemName: name)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(accent)
                .font(.system(size: size, weight: .semibold))
                .id(name)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
    }
}
