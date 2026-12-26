import SwiftUI

/// The two bottom-anchored HUD styles — `.pill` and `.mini` — sharing one
/// pop-up choreography. The shape sits at the bottom-centre of the panel's
/// canvas (the controller parks the canvas just above the Dock) and pops in
/// with a short rise + scale + fade rather than the island's
/// slide-from-behind-the-edge: there's no screen edge to emerge from down
/// here, and a shape sliding out of thin air above the Dock reads as a
/// glitch. Dismiss is a quick fade-and-sink.
///
/// Motion rides the transaction of the controller's `withAnimation` around
/// `context.revealed`, exactly like `IslandView`. Reduce Motion drops the
/// rise/scale and keeps the fade.
struct CompactHUDView: View {
    @Environment(AppState.self) private var state
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let context: HUDContext
    /// `.pill` or `.mini`. (`.island` is `IslandView`'s job; passing it here
    /// renders the pill.)
    let style: HUDStyle

    /// Room left under the shape, inside the canvas, for its drop shadow.
    /// The controller lowers the canvas by this much so the visible shape
    /// still rests exactly `HUDStyle.bottomInset` above the Dock.
    static let shadowBleed: CGFloat = 20

    /// Flips true the first time the pipeline goes live and stays true, so
    /// the dismiss animation always has content to carry away — by the time
    /// we're hiding, the pipeline is already `.idle`. Mirrors `IslandView`'s
    /// `displayMode` retention.
    @State private var shown = false
    @State private var hovering = false

    private var isMini: Bool { style == .mini }

    private var active: Bool {
        let s = state.pipeline.state
        if s.isActive { return true }
        if case .done = s { return true }
        if case .failed = s { return true }
        return false
    }

    /// Whether a click on the pill should commit. Only `.recording` — the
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

    var body: some View {
        let revealed = context.revealed
        ZStack(alignment: .bottom) {
            if shown {
                CompactHUDContent(style: style, hovering: hovering)
                    .padding(.horizontal, isMini ? 11 : 14)
                    .padding(.vertical, isMini ? 6 : 9)
                    // Keep the content inside the shape while it springs
                    // (see IslandView: the preview outlived the shrink).
                    .clipShape(RoundedRectangle(cornerRadius: isMini ? 40 : 20, style: .continuous))
                    .background(chrome)
                    .onHover { hovering = $0 }
                    // Click the pill: stop and transcribe while recording,
                    // or open the file on a journal result. The leading glyph
                    // is the cancel target and handles its own clicks, so the
                    // two don't collide.
                    .contentShape(Rectangle())
                    .onTapGesture { handleTap() }
                    .help(tapHint)
                    .padding(.bottom, Self.shadowBleed)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .offset(y: reduceMotion || revealed ? 0 : 18)
        .scaleEffect(reduceMotion || revealed ? 1 : 0.9, anchor: .bottom)
        .opacity(revealed ? 1 : 0)
        // The mini badge is always dark-on-black; the pill's material adapts
        // to the system appearance like the original HUD did.
        .transformEnvironment(\.colorScheme) { scheme in
            if isMini { scheme = .dark }
        }
        .onAppear { if active { shown = true } }
        .onChange(of: active) { _, new in
            if new { shown = true }
        }
    }

    @ViewBuilder private var chrome: some View {
        // Each branch is an explicit ZStack: the halo behind the shape.
        if isMini {
            ZStack {
                HUDGlow(shape: Capsule(), halo: 12)
                Capsule()
                    .fill(Color.black.opacity(0.88))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            }
        } else {
            // Rounded rect rather than a true capsule: a single row is a
            // near-capsule at this radius, and the taller two-row layout
            // (with the live preview) still reads as one card instead of
            // sprouting 40 pt semicircular ends.
            ZStack {
                HUDGlow(shape: RoundedRectangle(cornerRadius: 20, style: .continuous), halo: 16)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
            }
        }
    }
}

/// State-by-state content for the compact styles. Same information as the
/// island, squeezed: while listening both styles are one row — glyph, meter,
/// mode — with the pill adding a two-line live preview underneath when
/// that's on; working stages are a pulsing glyph plus the stage name.
/// Hovering (only possible while the pipeline is cancellable) swaps the
/// leading glyph for a ✕ — the pointer counterpart of Esc.
///
/// Mirrors `DictationIslandContent`'s retention trick: the pipeline snaps to
/// `.idle` the instant a dictation finishes, in the same beat the dismiss
/// starts, so during `.idle` we render the last non-idle state and let it
/// fade out with its text intact.
struct CompactHUDContent: View {
    @Environment(AppState.self) private var state
    @State private var deviceManager = AudioDeviceManager.shared
    /// `.pill`, `.mini`, or `.islandSmall` (which uses the pill layout on
    /// the island's chrome). Only `.mini` changes the layout.
    let style: HUDStyle
    let hovering: Bool
    /// Draw the live preview under the row. The island's compact style turns
    /// this off and draws it below a fixed-height row area itself (see
    /// `IslandView`), so its shape grows in the same layout pass as the text.
    var showsPreview = true

    @State private var lastNonIdleState: PipelineState?

    private var isMini: Bool { style == .mini }
    /// The small island is a fixed width, wider than these rows: rather than
    /// sit centred in it, they start at its leading edge and push the wave
    /// out to the trailing one, as the big island does.
    private var spreads: Bool { style == .islandSmall }

    private var renderState: PipelineState {
        let live = state.pipeline.state
        if case .idle = live { return lastNonIdleState ?? live }
        return live
    }

    // Type ramp per style. Everything rounded, like the island.
    private var titleFont: Font { .system(size: 12, weight: .semibold, design: .rounded) }
    private var bodyFont: Font { .system(size: isMini ? 11 : 12, weight: isMini ? .medium : .regular, design: .rounded) }
    private var subtitleFont: Font { .system(size: 9.5, weight: .medium, design: .rounded) }
    private var hintFont: Font { .system(size: 9, weight: .medium, design: .rounded) }
    private var glyphSize: CGFloat { isMini ? 13 : 16 }
    private var gap: CGFloat { isMini ? 8 : 10 }
    /// Width of the listening layout when the live preview is on (pill and
    /// small island) — the preview well and the meter row above it share
    /// it, so the row's bars stretch to exactly the well's edges.
    private static let previewWidth: CGFloat = 300

    var body: some View {
        content
            .frame(maxWidth: spreads ? .infinity : nil, alignment: .leading)
            // Floor so the pill doesn't bob in height between one- and
            // two-line states.
            .frame(minHeight: isMini ? 20 : 24)
            .animation(.snappy(duration: 0.25), value: stateKey)
            .onChange(of: liveStateKey) { _, _ in
                let live = state.pipeline.state
                if case .idle = live { return }
                // Cache on case transitions only — `.done`'s text is fixed
                // at the moment it's entered, which is exactly what the
                // dismiss should carry. (Per-level `.recording` churn keeps
                // the same key, so this doesn't fire per meter tick.)
                lastNonIdleState = live
            }
    }

    /// Every working stage renders through one `stageRow`, outside the
    /// switch, so a stage change updates the row in place (rolling title,
    /// cross-faded glyph, the wave never restarting). See the island.
    @ViewBuilder private var content: some View {
        if let stage = HUDStage.of(renderState) {
            stageRow(stage)
        } else {
            nonWorkingContent
        }
    }

    @ViewBuilder private var nonWorkingContent: some View {
        switch renderState {
        case .idle:
            EmptyView()
        case .warmingUp(let kind):
            // Bluetooth mics need a few seconds of HFP negotiation before
            // buffers flow — say so, as the island does, so the user doesn't
            // think they've been recording already. The badge says it in
            // words too: a bare antenna glyph only told people who already
            // knew what it meant that they should wait before speaking.
            HStack(spacing: gap) {
                leadingGlyph("antenna.radiowaves.left.and.right", accent: kind.tint, pulse: true)
                if isMini {
                    Text("Connecting mic…")
                        .font(bodyFont)
                        .foregroundStyle(.primary)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Connecting microphone")
                            .font(titleFont)
                            .foregroundStyle(.primary)
                        Text(deviceManager.activeInputDeviceName())
                            .font(subtitleFont)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .clampWidth(220)
                }
                if spreads { Spacer(minLength: gap) }
                WorkingWave(tint: kind.tint, bars: isMini ? 4 : 5, height: isMini ? 11 : 14,
                            barWidth: isMini ? 2.5 : 3, gap: isMini ? 2 : 2.5,
                            paused: state.pipeline.state == .idle)
            }
        case .recording(let level, let kind, let interim):
            recording(level: level, kind: kind, interim: interim)
        case .capturingSelection, .loadingModel, .transcribing, .readingScreen, .formatting,
             .fixingGrammar, .restructuring, .translating, .assisting, .compacting:
            EmptyView()   // drawn by `stageRow` in `content`
        case .done(let text, let pasted, let note):
            HStack(spacing: gap) {
                Image(systemName: doneIcon(pasted: pasted))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, doneTint(pasted: pasted))
                    .font(.system(size: glyphSize, weight: .semibold))
                    .popIn()
                VStack(alignment: .leading, spacing: 1) {
                    InkReveal(text: text)
                        .font(bodyFont)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let note, !isMini {
                        Text(note)
                            .font(subtitleFont)
                            // See the island: orange means "act on this", and
                            // a journal note isn't that.
                            .foregroundStyle(state.pipeline.lastDeliveryWasJournal
                                             ? CaptureKind.journal.tint : Color.hudOrange)
                            .lineLimit(1)
                    }
                }
                .clampWidth(isMini ? 220 : 300)
            }
        case .failed(let message):
            HStack(spacing: gap) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.hudOrange)
                    .font(.system(size: glyphSize))
                Text(message)
                    .font(bodyFont)
                    .foregroundStyle(.primary)
                    .lineLimit(isMini ? 1 : 2)
                    .clampWidth(isMini ? 240 : 300)
            }
        }
    }

    /// Listening: one row, everything on a single centre line — the dot (or
    /// assistant glyph), the meter, and the mode. No "Listening" caption:
    /// the pulsing dot and live bars already say it. In the pill with the
    /// preview on, the row takes the well's width and the bars stretch to
    /// fill the gap between dot and chip; otherwise the meter is a fixed run
    /// and the row hugs its content. The mini badge keeps the mode name up
    /// the whole time (it's the only mode feedback the badge has, and Tab
    /// cycling re-renders it in place).
    @ViewBuilder
    private func recording(level: Float, kind: CaptureKind, interim: String) -> some View {
        let isContinuation = kind == .assistant && state.pipeline.nextAssistantIsContinuation
        let tint = kind.tint
        let previewOn = !isMini && state.settings.realtimeInterimEnabled
        let silentMic = state.pipeline.silentMicName
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: gap) {
                switch kind {
                case .assistant:
                    leadingGlyph(isContinuation ? "bubble.left.and.bubble.right.fill" : "wand.and.stars", accent: tint)
                case .journal:
                    leadingGlyph("book.closed.fill", accent: tint)
                case .dictation:
                    cancelSlot { RecordingDot() }
                }
                if let silentMic {
                    // Over the meter's slot and the mode's: which mic it is
                    // matters more than the mode until there's sound.
                    Text("No sound from \(silentMic)")
                        .font(isMini ? .system(size: 11, weight: .semibold, design: .rounded) : subtitleFont)
                        .foregroundStyle(Color.hudOrange)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: isMini ? 230 : (previewOn ? .infinity : 270), alignment: .leading)
                        .transition(.opacity)
                } else {
                    Waveform(
                        level: level,
                        tint: tint,
                        barCount: isMini ? 10 : (previewOn ? 22 : 14),
                        height: isMini ? 14 : 20
                    )
                    .frame(width: previewOn ? nil : (isMini ? 46 : 82))
                    .transition(.opacity)
                }
                DeliveryTargetBadge(size: isMini ? 13 : 16)
                if silentMic != nil {
                    EmptyView()
                } else if kind == .assistant {
                    if !isMini {
                        Text(isContinuation ? "Following up" : "Speak your instruction")
                            .font(subtitleFont)
                            .foregroundStyle(tint)
                            .lineLimit(1)
                    }
                } else if kind == .journal {
                    if !isMini {
                        Text("Journal")
                            .font(subtitleFont)
                            .foregroundStyle(tint)
                            .lineLimit(1)
                    }
                } else if isMini {
                    if state.settings.realtimeInterimEnabled {
                        // One line, in the row, at a fixed height. The slot
                        // takes no room until the first words land, then
                        // opens to its full width in ONE spring and stays
                        // there — the words fill it, cut at the head so the
                        // newest stay in view. Growing word by word read as
                        // the badge twitching.
                        Text(interim.trimmingCharacters(in: .whitespaces))
                            .font(.system(size: 11, weight: .regular, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.head)
                            // Swap the words, don't crossfade them: once the
                            // line is cut at the head every character shifts,
                            // and a crossfade drew two offset copies.
                            .contentTransition(.identity)
                            .frame(width: interim.isEmpty ? 0 : Self.miniPreviewWidth, alignment: .leading)
                            .clipped()
                            .opacity(interim.isEmpty ? 0 : 1)
                            // A closed slot gives back the row's spacing too.
                            .padding(.trailing, interim.isEmpty ? -gap : 0)
                            .animation(.spring(response: 0.42, dampingFraction: 0.86), value: interim.isEmpty)
                    }
                    Text(state.pipeline.currentMode.name)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                } else {
                    // Same Accessibility gate as the island: only promise
                    // "Tab → next" when the CGEventTap can actually swallow
                    // Tab.
                    let canCycle = TextInjector.hasAccessibilityPermission()
                    ModeChip(
                        name: state.pipeline.currentMode.name,
                        nextName: canCycle ? state.pipeline.nextCycleMode?.name : nil
                    )
                }
            }
            // Tab cycling changes the name's width; ease the shape along
            // rather than snapping.
            .animation(.snappy(duration: 0.2), value: state.pipeline.currentMode.id)
            .animation(.snappy(duration: 0.25), value: silentMic)
            // Live preview under the row: nothing until the first words,
            // then it grows a line at a time to three (see InterimPreview).
            if previewOn {
                if showsPreview { InterimPreview(text: interim, tint: tint, appearDelay: 0.2) }
            }
        }
        // The pill holds a fixed width for its preview; on the island the
        // row spans the shape, like the preview the island draws below it.
        .frame(width: previewOn && showsPreview ? Self.previewWidth : nil)
        .frame(maxWidth: previewOn && !showsPreview ? .infinity : nil)
    }

    /// Widest the mini badge's one line of preview gets before it truncates.
    private static let miniPreviewWidth: CGFloat = 200

    /// A working stage: glyph, rolling title, and the working wave in the
    /// stage's colour. The pill adds the Esc hint under the title; the badge
    /// is glyph, one word and a smaller wave.
    private func stageRow(_ stage: HUDStage) -> some View {
        HStack(spacing: gap) {
            cancelSlot {
                StageGlyph(name: stage.icon, accent: stage.accent, size: glyphSize)
            }
            if isMini {
                RollingTitle(text: stage.shortTitle)
                    .font(bodyFont)
                    .foregroundStyle(.primary)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    RollingTitle(text: stage.title)
                        .font(titleFont)
                        .foregroundStyle(.primary)
                    Text("Esc to cancel")
                        .font(hintFont)
                        .foregroundStyle(.tertiary)
                }
            }
            if spreads { Spacer(minLength: 0) }
            DeliveryTargetBadge(size: isMini ? 13 : 16)
            WorkingWave(tint: stage.accent, bars: isMini ? 4 : 5, height: isMini ? 11 : 14,
                        barWidth: isMini ? 2.5 : 3, gap: isMini ? 2 : 2.5,
                        paused: state.pipeline.state == .idle)
        }
    }

    private func leadingGlyph(_ name: String, accent: Color, pulse: Bool = false) -> some View {
        cancelSlot {
            PulsingGlyph(name: name, accent: accent, size: glyphSize, pulse: pulse)
        }
    }

    /// The leading glyph's slot doubles as the pointer cancel target: while
    /// hovering a cancellable state it shows a ✕ instead. Fixed-size so the
    /// swap never shifts the row.
    private func cancelSlot<G: View>(@ViewBuilder glyph: () -> G) -> some View {
        CancelSlot(
            active: hovering && state.pipeline.state.canCancel,
            size: glyphSize + 4,
            glyph: glyph()
        ) {
            state.pipeline.cancelInFlight()
        }
    }

    /// Content-swap animation key, derived from what's RENDERED (so the
    /// dismiss doesn't animate a swap to empty when the live state hits
    /// `.idle`). `liveStateKey` tracks the actual pipeline for the cache.
    /// Icon for the terminal frame. A journal entry went to a file, so it
    /// gets neither the paste tick nor the clipboard glyph.
    private func doneIcon(pasted: Bool) -> String {
        if state.pipeline.lastDeliveryWasJournal { return "book.closed.fill" }
        return pasted ? "checkmark.circle.fill" : "doc.on.clipboard.fill"
    }

    /// Blue for a delivery that landed where it was meant to (pasted, or
    /// written to the journal); orange only when the user has to do something
    /// about it.
    private func doneTint(pasted: Bool) -> Color {
        if state.pipeline.lastDeliveryWasJournal { return CaptureKind.journal.tint }
        return pasted ? .brandBlue : .hudOrange
    }

    private var stateKey: String { Self.key(for: renderState) }
    private var liveStateKey: String { Self.key(for: state.pipeline.state) }

    private static func key(for s: PipelineState) -> String {
        switch s {
        case .idle: "idle"
        case .capturingSelection: "capturingSelection"
        case .warmingUp: "warmingUp"
        case .recording: "recording"
        case .loadingModel(.speech): "loadingSpeechModel"
        case .loadingModel(.language): "loadingLanguageModel"
        case .transcribing: "transcribing"
        case .readingScreen: "readingScreen"  // one identity: the two purposes never follow each other
        case .formatting: "formatting"
        case .fixingGrammar: "fixingGrammar"
        case .restructuring: "restructuring"
        case .translating: "translating"
        case .assisting: "assisting"
        case .compacting: "compacting"
        case .done: "done"
        case .failed: "failed"
        }
    }
}

private struct PulsingGlyph: View {
    let name: String
    let accent: Color
    let size: CGFloat
    let pulse: Bool
    @State private var on = false

    var body: some View {
        Image(systemName: name)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(accent)
            .font(.system(size: size, weight: .semibold))
            .scaleEffect(pulse ? (on ? 1.08 : 0.94) : 1)
            .animation(pulse ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default, value: on)
            .onAppear { on = true }
    }
}

private struct CancelSlot<G: View>: View {
    let active: Bool
    let size: CGFloat
    let glyph: G
    let cancel: () -> Void

    var body: some View {
        ZStack {
            if active {
                Button(action: cancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: size * 0.55, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: size, height: size)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Cancel (Esc)")
                .transition(.opacity.combined(with: .scale(scale: 0.7)))
            } else {
                glyph
            }
        }
        .frame(width: size, height: size)
        .animation(.snappy(duration: 0.16), value: active)
    }
}

/// Sizes its child to the child's ideal width, capped — "shrink to fit, but
/// no wider than this". A plain `.frame(maxWidth:)` is greedy (it takes the
/// whole proposal up to the cap), which would pad every result pill out to
/// its maximum even for a three-word dictation; `.fixedSize()` goes the
/// other way and defeats the cap entirely. The child is then proposed the
/// clamped width so `lineLimit`/truncation still kick in past the cap.
private struct ClampWidth: Layout {
    let cap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(.unspecified)
        let width = min(ideal.width, cap)
        let fitted = child.sizeThatFits(ProposedViewSize(width: width, height: proposal.height))
        return CGSize(width: width, height: fitted.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let child = subviews.first else { return }
        child.place(
            at: bounds.origin,
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
        )
    }
}

private extension View {
    func clampWidth(_ cap: CGFloat) -> some View {
        ClampWidth(cap: cap) { self }
    }
}
