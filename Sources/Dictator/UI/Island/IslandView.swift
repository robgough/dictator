import SwiftUI

/// The island itself: a black shape anchored to the top-centre of the
/// screen, springing between sizes as content changes. On notched screens
/// it sits flush to the top edge at least as wide as the notch — black on
/// black with the housing, content below the camera area. On plain screens
/// the transient dictation states still sit flush-top.
///
/// All motion happens here in SwiftUI — the panel never animates its frame.
struct IslandView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let context: HUDContext
    /// The "Small island" style: same chrome, notch merge and slide, at
    /// two-thirds the width, hosting the compact single-row content the
    /// bottom pill uses instead of the full `DictationIslandContent`.
    var compact = false

    /// The last non-hidden mode, retained so the retract animation has
    /// content to slide away — by the time we're hiding, `mode` itself has
    /// already gone `.hidden`.
    @State private var displayMode: Mode?

    private enum Mode: Equatable {
        case hidden
        case dictation
    }

    private var mode: Mode {
        let s = state.pipeline.state
        let dictationActive: Bool = {
            if s.isActive { return true }
            if case .done = s { return true }
            if case .failed = s { return true }
            return false
        }()
        return dictationActive ? .dictation : .hidden
    }

    /// Measured height of the current island, so the tuck offset is exactly
    /// "just past hidden" rather than the full canvas. Tucking the full
    /// canvas height meant ~40% of the spring's travel happened above the
    /// screen edge — the shape entered view at peak velocity and the
    /// emergence read as a blink rather than a slide.
    @State private var islandHeight: CGFloat = IslandPanel.canvasSize.height

    var body: some View {
        let geo = context.geometry

        ZStack(alignment: .top) {
            if let displayMode {
                island(for: displayMode, geo: geo)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.height
                    } action: { height in
                        islandHeight = height
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: displayMode)
        // Emergence: slide up behind the screen's top edge when tucked —
        // the panel sits flush with the screen top, so anything offset
        // above it is clipped by the window, and on notched Macs the shape
        // visibly retracts INTO the housing. The animation rides the
        // transaction of the controller's withAnimation around the
        // `revealed` mutation. Reduce Motion swaps the slide for a fade.
        .offset(y: reduceMotion || context.revealed ? 0 : -(islandHeight + 32))
        .opacity(reduceMotion && !context.revealed ? 0 : 1)
        .environment(\.colorScheme, .dark)
        // Seed on mount too: with the HUD style switched mid-dictation the
        // view can be created while the pipeline is already live, and
        // `onChange` alone would leave it blank until the next transition.
        .onAppear { if mode != .hidden { displayMode = mode } }
        .onChange(of: mode) { _, new in
            if new != .hidden { displayMode = new }
        }
    }

    /// Extra shape height hidden above the screen edge. The reveal spring
    /// overshoots downward by a few points before settling; without this
    /// bleed the island's top briefly detaches from the screen edge —
    /// jarring, especially on plain monitors where there's no black housing
    /// to mask it. The bleed sits in the window's clipped region at rest,
    /// so it costs nothing visually.
    private static let topBleed: CGFloat = 28

    @ViewBuilder
    private func island(for mode: Mode, geo: NotchGeometry) -> some View {
        // Every mode docks flush with the top edge.
        content(for: mode)
            .frame(width: width(for: mode, geo: geo))
            .padding(.top, geo.topInset + Self.topBleed)   // clear notch / menu bar / bleed
            // Content stays inside the shape while it springs: when recording
            // ends the preview fades as the island shrinks, and without this
            // its last lines hung below the shape on the desktop.
            .clipShape(IslandShape())
            .background(
                ZStack {
                    HUDGlow(shape: IslandShape(), halo: compact ? 14 : 18)
                    IslandShape()
                        .fill(.black)
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                }
            )
            // Click the island itself: while recording it stops and
            // transcribes, and on a journal result it opens the file that was
            // just written. The panel already takes clicks whenever the
            // pipeline is cancellable, so the shape was pointable but inert;
            // the ✕ ear is an overlay and therefore still wins its own corner.
            .contentShape(Rectangle())
            .onTapGesture { handleTap() }
            .help(tapHint)
            .overlay(alignment: .topTrailing) {
                // Cancel hotspot in the island's right "ear" — the empty black
                // strip beside the notch (the island is wider than the notch), at
                // notch level so it never pushes the content below. The whole
                // corner is the click target; Esc still cancels too.
                cancelEar(mode: mode, geo: geo)
                    .padding(.top, Self.topBleed)          // drop below the parked bleed → screen-top / notch level
                    .padding(.trailing, 10)
            }
            .offset(y: -Self.topBleed)                     // park the bleed above the screen edge
    }

    @ViewBuilder
    private func cancelEar(mode: Mode, geo: NotchGeometry) -> some View {
        if case .dictation = mode, state.pipeline.state.canCancel {
            CancelEarButton(topInset: geo.topInset) {
                state.pipeline.cancelInFlight()
            }
        }
    }

    @ViewBuilder
    private func content(for mode: Mode) -> some View {
        switch mode {
        case .hidden:
            EmptyView()
        case .dictation:
            // The row area keeps the fixed height every state has always had;
            // the live preview hangs below it, inside the shape. The island
            // takes its height from this stack in the same layout pass as the
            // preview's own growth, so shape and text move together. (It used
            // to be a fixed frame told the line count by a preference, which
            // lagged a frame and re-centred the row in between: the jump.)
            // At three lines the full island plus a notch's inset is ~216 pt,
            // inside IslandPanel's 220 pt canvas: more would need a taller one.
            VStack(spacing: 0) {
                Group {
                    if compact {
                        // No hover-cancel in the glyph slot here: the island's
                        // ear is its pointer cancel target.
                        CompactHUDContent(style: .islandSmall, hovering: false, showsPreview: false)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        DictationIslandContent(showsPreview: false)
                    }
                }
                .frame(height: compact ? 44 : 90)
                if let preview = livePreview {
                    // Overlaps the row area's bottom margin by exactly that
                    // margin and gives it back underneath, so the first line
                    // sits where it always did under the meter row.
                    let margin: CGFloat = compact ? 10 : 23
                    InterimPreview(text: preview.text, tint: preview.tint)
                        .padding(.horizontal, compact ? 18 : 22)
                        .padding(.top, -margin)
                        // A little more under the text than the row area's
                        // margin on the small island, which read as cramped.
                        .padding(.bottom, compact ? 13 : margin)
                        .transition(.opacity)
                }
            }
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: livePreview == nil)
        }
    }

    /// Whether a click on the shape should commit. Only `.recording` — the
    /// thinking states have nothing to stop.
    private var isRecording: Bool {
        if case .recording = state.pipeline.state { return true }
        return false
    }

    /// A journal result is on screen, so clicking can show it.
    private var canOpenJournal: Bool {
        if case .done = state.pipeline.state { return state.pipeline.lastJournalURL != nil }
        return false
    }

    private func handleTap() {
        if isRecording {
            state.pipeline.commitRecording()
        } else if canOpenJournal, let url = state.pipeline.lastJournalURL {
            // The journal window, on the day it landed — not the raw file.
            JournalWindowController.shared.show(fileURL: url)
        }
    }

    private var tapHint: String {
        if isRecording { return "Click to stop \u{2014} \u{2715} to cancel" }
        if canOpenJournal { return "Click to open it in your journal" }
        return ""
    }

    /// The live preview's text and colour while recording with the setting
    /// on; nil otherwise.
    private var livePreview: (text: String, tint: Color)? {
        guard state.settings.realtimeInterimEnabled,
              case .recording(_, let kind, let interim) = state.pipeline.state
        else { return nil }
        return (interim, kind.tint)
    }

    private func width(for mode: Mode, geo _: NotchGeometry) -> CGFloat {
        switch mode {
        case .hidden: 0
        case .dictation: compact ? 360 : 520
        }
    }
}

/// The cancel target that lives in the island's right "ear", at notch level.
/// A roomy invisible hit-zone (the whole corner) around a faint ✕ that
/// brightens on hover. Cancelling is also bound to Esc by `KeyInterceptMonitor`,
/// so this is the pointer affordance for the same action.
private struct CancelEarButton: View {
    let topInset: CGFloat
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(hovering ? 0.95 : 0.45))
                // Fill the notch-height strip and a slice of the ear so the
                // whole top-right corner is an easy target, not just the glyph.
                .frame(width: 40, height: max(22, topInset))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Cancel (Esc)")
    }
}

/// Top-anchored island silhouette: square shoulders that meet the screen's
/// top edge (merging with the notch housing where there is one), rounded
/// bottom corners.
private struct IslandShape: Shape {
    func path(in rect: CGRect) -> Path {
        let radius = min(18, rect.height / 2)
        return Path(
            roundedRect: rect,
            cornerRadii: RectangleCornerRadii(
                topLeading: 0, bottomLeading: radius,
                bottomTrailing: radius, topTrailing: 0
            )
        )
    }
}
