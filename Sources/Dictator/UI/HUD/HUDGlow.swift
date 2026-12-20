import SwiftUI

/// A soft multicolour halo around the HUD's shape, so it's findable at a
/// glance — a black island or a dark pill on a dark desktop was easy to miss
/// entirely. The colours lead with the flow's own (blue dictation, indigo
/// assistant, mint journal) or the working stage's, and the halo breathes
/// with the voice while recording: brighter as you speak.
///
/// Cost is the point of the design. The HUD motion rule (see `HUDMotion`)
/// bans blur, animated shadows and masks because they render through an
/// offscreen surface every frame. The halo is none of those: a `Canvas`
/// strokes the outline over and over, widening and fading — a blur by hand —
/// clipped to outside the shape, and that drawing is equatable on its colours
/// alone, so it redraws only when the colours or size change. Everything that
/// moves (the voice-driven brightness, the crossfade between stages) is plain
/// opacity, which only composites.
struct HUDGlow<S: Shape>: View {
    let shape: S
    /// How far the halo reaches past the shape. Keep it inside the panel:
    /// `CompactHUDView.shadowBleed` below the pill, the canvas margin around
    /// the island.
    var halo: CGFloat = 18

    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let look = Self.look(for: state.pipeline.state)
        ZStack {
            DriftingGlow(shape: shape, colors: look.colors, halo: halo,
                         paused: look.intensity == 0 || reduceMotion)
                .id(look.colors)
                .transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.45), value: look.colors)
        // Light desktops need less of it to read, and a full-strength halo on
        // white looks like a highlighter.
        .opacity(look.intensity * (scheme == .dark ? 1 : 0.7))
        .animation(.easeOut(duration: 0.16), value: look.intensity)
        .padding(-halo)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Look {
        let colors: [Color]
        let intensity: Double
    }

    private static func look(for state: PipelineState) -> Look {
        switch state {
        case .idle:
            return Look(colors: palette(.brandBlue), intensity: 0)
        case .warmingUp(let kind):
            return Look(colors: palette(kind.tint), intensity: 0.4)
        case .recording(let level, let kind, _):
            // The meter's level is already smoothed upstream; a little gain
            // so ordinary speech reaches most of the range.
            let voice = min(1, Double(max(0, level)) * 1.6)
            return Look(colors: palette(kind.tint), intensity: 0.45 + 0.55 * voice)
        case .done:
            return Look(colors: palette(.brandBlue), intensity: 0.55)
        case .failed:
            return Look(colors: [.hudPink, .hudOrange, .hudPink], intensity: 0.6)
        default:
            let accent = HUDStage.of(state)?.accent ?? .hudPurple
            return Look(colors: palette(accent), intensity: 0.7)
        }
    }

    /// Three stops, left to right: the lead colour, then two neighbours
    /// from the HUD palette.
    private static func palette(_ lead: Color) -> [Color] {
        let neighbours: (Color, Color) = switch lead {
        case .hudMint, .hudTeal: (.hudTeal, .brandBlue)
        case .hudIndigo: (.hudPurple, .hudPink)
        case .hudPurple: (.hudPink, .brandBlue)
        case .hudPink: (.hudOrange, .hudPurple)
        default: (.hudPurple, .hudPink)
        }
        return [lead, neighbours.0, neighbours.1]
    }
}

/// Movement without redrawing: the halo is drawn three times with its
/// colours rotated one place each time (lead–a–b, a–b–lead, b–lead–a), and
/// those three fixed drawings crossfade in a slow cycle, so the colours seem
/// to travel along the HUD. Each `GlowStroke` is equatable and never changes
/// while this runs; the timeline only moves their opacities, which
/// composite. One cycle takes `period` seconds; paused when the halo is
/// invisible or Reduce Motion is on.
private struct DriftingGlow<S: Shape>: View {
    let shape: S
    let colors: [Color]
    let halo: CGFloat
    let paused: Bool

    private static var period: Double { 7 }

    var body: some View {
        let layers = (0..<colors.count).map { k in
            Array(colors[k...] + colors[..<k])
        }
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { timeline in
            let phase = paused ? 0 : timeline.date.timeIntervalSinceReferenceDate / Self.period
            ZStack {
                ForEach(layers.indices, id: \.self) { k in
                    GlowStroke(shape: shape, colors: layers[k], halo: halo)
                        .equatable()
                        .opacity(Self.weight(layer: k, of: layers.count, phase: phase))
                }
            }
        }
    }

    /// Raised-cosine weights, one peak per layer spread evenly round the
    /// cycle; they sum to 1 at every phase, so the halo's overall strength
    /// doesn't pulse as it drifts.
    private static func weight(layer k: Int, of n: Int, phase: Double) -> Double {
        guard n > 1 else { return 1 }
        let angle = 2 * Double.pi * (phase - Double(k) / Double(n))
        return (1 + cos(angle)) / Double(n)
    }
}

/// The halo itself: the outline stroked at widening widths, each fainter,
/// clipped to outside the shape so a translucent chrome isn't tinted from
/// below. Equatable on its inputs, so voice-driven opacity changes above it
/// never redraw it.
private struct GlowStroke<S: Shape>: View, Equatable {
    let shape: S
    let colors: [Color]
    let halo: CGFloat

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.colors == b.colors && a.halo == b.halo
    }

    private static var passes: Int { 14 }

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            let path = shape.path(in: bounds.insetBy(dx: halo, dy: halo))
            context.clip(to: path, options: .inverse)
            // Left to right rather than round a centre: the HUD is several
            // times wider than tall, so a conic gradient put one colour on
            // the whole top edge and another on the whole bottom.
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: colors),
                startPoint: CGPoint(x: bounds.minX + halo, y: bounds.midY),
                endPoint: CGPoint(x: bounds.maxX - halo, y: bounds.midY))
            for pass in 0..<Self.passes {
                // Widths from a hairline to the full reach; the stacked
                // passes overlap most at the edge, so the falloff comes out
                // of the geometry, and the outermost passes are close to
                // transparent so the halo has no visible outer rim.
                let t = Double(pass) / Double(Self.passes - 1)
                var layer = context
                layer.opacity = 0.11 * pow(1 - t, 1.6) + 0.006
                layer.stroke(path, with: shading, lineWidth: 2 + halo * 2 * t)
            }
        }
    }
}
