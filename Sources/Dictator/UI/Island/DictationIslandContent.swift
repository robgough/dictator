import SwiftUI

// Accent tints live in HUDPalette.swift (shared with the compact HUD styles).

struct DictationIslandContent: View {
    /// Draw the live preview inside the recording layout. `IslandView` turns
    /// this off and draws the preview below a fixed-height row area itself,
    /// so the island's shape grows in the same layout pass as the text.
    var showsPreview = true
    @Environment(AppState.self) private var state
    @State private var deviceManager = AudioDeviceManager.shared

    /// The last non-idle pipeline state, kept so the retract has content to
    /// carry: when dictation finishes the pipeline snaps to `.idle` in the
    /// same beat the island starts sliding up, and rendering the live state
    /// made the text vanish instantly (and collapsed the shape under the
    /// in-flight offset animation). While the pipeline is live we render it
    /// directly — this cache is read only during `.idle`, i.e. the retract.
    @State private var lastNonIdleState: PipelineState?

    private var renderState: PipelineState {
        let live = state.pipeline.state
        if case .idle = live { return lastNonIdleState ?? live }
        return live
    }

    var body: some View {
        content
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // No background here — this renders inside the island's black
            // shape (IslandView owns the chrome). The forced-dark scheme up
            // there resolves .primary/.secondary light-on-black; the literal
            // accent colours above hold their values on black just as they
            // did over the old material.
            // Cancel now lives in the island's right ear (IslandView.cancelEar),
            // at notch level — out of the content area entirely.
            .animation(.snappy(duration: 0.25), value: stateKey)
            .onChange(of: liveStateKey) { _, _ in
                let live = state.pipeline.state
                if case .idle = live { return }
                // Cache on case transitions only — `.done`'s text is fixed
                // at the moment it's entered, which is exactly what the
                // retract should carry. (Per-level `.recording` churn keeps
                // the same key, so this doesn't fire per meter tick.)
                lastNonIdleState = live
            }
    }

    /// Every working stage renders through ONE `StatusRow`, outside the switch,
    /// so moving from Transcribing to Formatting changes that row in place —
    /// the title rolls, the glyph cross-fades and the wave keeps running —
    /// instead of tearing it down and building a new one.
    @ViewBuilder private var content: some View {
        if let stage = HUDStage.of(renderState) {
            StatusRow(stage: stage, paused: state.pipeline.state == .idle)
        } else {
            nonWorkingContent
        }
    }

    @ViewBuilder private var nonWorkingContent: some View {
        switch renderState {
        case .idle:
            EmptyView()
        case .warmingUp(let kind):
            // Bluetooth mics (AirPods, Beats, …) need 2–5 s for HFP profile
            // negotiation before AVAudioEngine actually starts producing
            // buffers. Surface that explicitly so the user doesn't think
            // they've been recording for the past few seconds.
            HStack(spacing: 14) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(kind.tint)
                    .font(.system(size: 22, weight: .semibold))
                    // NO `.symbolEffect(.variableColor … .repeating)` here: animated
                    // symbol effects render into an offscreen Metal surface, and
                    // allocating it during the warmup reveal made the main thread
                    // block in CA::Transaction::commit → wait_for_allocations →
                    // waitForCommitId for seconds (captured in dictator-stall-sample.txt).
                    // The working wave below already signals activity.
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connecting microphone")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(deviceManager.activeInputDeviceName())
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                WorkingWave(tint: kind.tint, bars: 7, height: 22, paused: state.pipeline.state == .idle)
            }
        case .recording(let level, let kind, let interim):
            // One row: dot (or assistant glyph), the meter stretching across
            // the middle, and a tight trailing column — the mode chip over
            // the live mic's name for dictation, title over prompt for the
            // assistant. No "Listening" caption (the pulsing dot and bars say
            // it) and no Esc hint here (the ear's ✕ is visible the whole
            // time); the working stages below keep their hint because
            // they're the ones that can run long.
            let isContinuation = kind == .assistant && state.pipeline.nextAssistantIsContinuation
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 16) {
                    switch kind {
                    case .assistant:
                        Image(systemName: isContinuation ? "bubble.left.and.bubble.right.fill" : "wand.and.stars")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(kind.tint)
                            .font(.system(size: 18, weight: .semibold))
                    case .journal:
                        Image(systemName: "book.closed.fill")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(kind.tint)
                            .font(.system(size: 18, weight: .semibold))
                    case .dictation:
                        RecordingDot()
                    }
                    MicMeter(silentMic: state.pipeline.silentMicName, level: level, tint: kind.tint, height: 44)
                        .frame(maxWidth: .infinity)
                    DeliveryTargetBadge(size: 22)
                    VStack(alignment: .trailing, spacing: 3) {
                        if kind == .assistant {
                            Text(isContinuation ? "Following up" : "Assistant")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(kind.tint)
                            Text(isContinuation ? "Continuing the conversation" : "Speak your instruction")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else if kind == .journal {
                            Text("Journal")
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .foregroundStyle(kind.tint)
                            Text(state.pipeline.currentMode.name)
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            // Mode chip — dictation only. Modes don't apply to
                            // Assistant Mode (separate flow, separate prompt).
                            // The "Tab → next" suffix only renders when Tab
                            // cycling will actually work — i.e. when
                            // Accessibility is granted so the CGEventTap can
                            // swallow Tab before it inserts a tab character
                            // into the focused app. Without AX we'd be
                            // promising a feature we can't deliver.
                            let canCycle = TextInjector.hasAccessibilityPermission()
                            ModeChip(
                                name: state.pipeline.currentMode.name,
                                nextName: canCycle ? state.pipeline.nextCycleMode?.name : nil
                            )
                            // The "No sound from…" warning names it instead.
                            if state.pipeline.silentMicName == nil {
                                Text(deviceManager.activeInputDeviceName())
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                    .frame(maxWidth: 180, alignment: .trailing)
                }
                // The preview well is RESERVED for the whole recording (with
                // a quiet placeholder until words arrive) rather than
                // inserted when text lands — appearing mid-recording resized
                // the island around the waveform row, which read as the
                // whole HUD jumping. Gated on the interim setting so users
                // who've turned the preview off never see the empty well.
                // Compact well: no caption (the bordered italic text already
                // reads as a draft) and the viewport sized so the top line
                // isn't clipped.
                if showsPreview, state.settings.realtimeInterimEnabled {
                    InterimPreview(text: interim, tint: kind.tint)
                }
            }
        case .capturingSelection, .loadingModel, .transcribing, .readingScreen, .formatting,
             .fixingGrammar, .restructuring, .translating, .assisting, .compacting:
            EmptyView()   // drawn by the single StatusRow in `content`
        case .done(let text, let pasted, let note):
            HStack(spacing: 14) {
                Image(systemName: doneIcon(pasted: pasted))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, doneTint(pasted: pasted))
                    .font(.system(size: 22, weight: .semibold))
                    .popIn()
                VStack(alignment: .leading, spacing: 2) {
                    InkReveal(text: text)
                        .font(.system(size: 14, weight: .regular, design: .rounded))
                        .lineLimit(note == nil ? 2 : 1)
                        .truncationMode(.tail)
                        .foregroundStyle(.primary)
                    if let note {
                        Text(note)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            // Orange is the "you need to do something" colour.
                            // A journal entry's note is just telling you where
                            // it went, so it wears the journal's own green.
                            .foregroundStyle(state.pipeline.lastDeliveryWasJournal
                                             ? CaptureKind.journal.tint : Color.hudOrange)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .failed(let message):
            HStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.hudOrange)
                    .font(.system(size: 22))
                Text(message)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// Content-swap animation key, derived from what's RENDERED (so the
    /// retract doesn't animate a swap to empty when the live state hits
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

/// The one row every working stage shares (see `content`): glyph, rolling
/// title over the Esc hint, and the working wave in the stage's colour.
private struct StatusRow: View {
    let stage: HUDStage
    let paused: Bool

    var body: some View {
        HStack(spacing: 14) {
            StageGlyph(name: stage.icon, accent: stage.accent, size: 22)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                RollingTitle(text: stage.title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                // Escape-cancel discoverability hint. Surfaced on every
                // "waiting" state — same set the KeyInterceptMonitor
                // listens on — so when something runs slow (or wedges)
                // the user already knows how to bail.
                Text("Press Esc to cancel")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            DeliveryTargetBadge(size: 22)
            WorkingWave(tint: stage.accent, bars: 7, height: 22, paused: paused)
        }
    }
}

/// Compact pill that names the active dictation mode, plus a "Tab → <next>"
/// suffix when the cycle has more than one entry. Renders inline in the HUD's
/// trailing column during `.recording` (dictation flow only).
struct ModeChip: View {
    let name: String
    let nextName: String?

    var body: some View {
        HStack(spacing: 4) {
            Text(name)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(Color.brandBlue)
            if let nextName {
                Text("⇥")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                Text(nextName)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            Capsule()
                .fill(Color.brandBlue.opacity(0.12))
        )
        .overlay(
            Capsule()
                .strokeBorder(Color.brandBlue.opacity(0.25), lineWidth: 0.5)
        )
        .padding(.top, 1)
    }
}

/// Live preview of the in-flight streaming transcript. It takes no room until
/// the first words land, then grows a line at a time as the text wraps, up to
/// `visibleLines`; past that the newest words stay pinned to the bottom and
/// the oldest line fades as it rises out of view. Each step is one spring, and
/// the HUD's shape sizes to its content, so the HUD expands with the speech
/// rather than opening on an empty well.
///
/// The words sit straight on the HUD rather than in an inset box: the box,
/// grey italics in a recessed well, read as a disabled field rather than
/// speech. What marks it as a draft is the live edge — the last few words,
/// which the engine may still revise, are dimmer and firm up as they settle
/// (see `StreamingTranscript`).
struct InterimPreview: View {
    let text: String
    /// The most lines shown before the oldest is clipped away.
    var visibleLines: Int = 3
    /// The capture's colour, for the caret.
    var tint: Color = .brandBlue
    /// Passed to `StreamingTranscript.appearDelay`: non-zero where the
    /// container grows upward.
    var appearDelay: Double = 0

    /// Vertical room per line of the preview font (13 pt SF Rounded).
    static let lineSlot: CGFloat = 17
    /// Clear space under the newest line, so descenders aren't clipped at the
    /// viewport's bottom edge.
    static let bottomInset: CGFloat = 3
    /// Space between the meter row and the first line, once there is one.
    static let gap: CGFloat = 6

    /// Height the preview adds under the meter row when showing `lines`.
    static func height(lines: Int) -> CGFloat {
        lines == 0 ? 0 : gap + CGFloat(lines) * lineSlot + bottomInset
    }

    /// Lines the text fills at the current width, from its measured height.
    @State private var contentLines = 0

    private var shownLines: Int {
        text.isEmpty ? 0 : min(max(1, contentLines), visibleLines)
    }

    var body: some View {
        // Sized and placed in ONE layout pass by `PreviewViewport`: the
        // text's natural height, capped at `visibleLines`, pinned to the
        // bottom. Two earlier versions jumped at every wrap because they
        // measured the text and resized a frame later — a scroll view whose
        // offset was clamped late, then a frame fed a measured line count,
        // which for one frame squeezed two lines into a one-line viewport.
        // Here the height comes from the text itself, and the spring on
        // `text` carries the growth with the words.
        //
        // Word-level animated transcript, tuned for the realtime engine's
        // constant whole-buffer re-decodes: unchanged words slide, replaced
        // words cross-fade, new words rise in — only what changed moves.
        PreviewViewport(maxHeight: text.isEmpty ? 0 : CGFloat(visibleLines) * Self.lineSlot + Self.bottomInset) {
            StreamingTranscript(target: text, caretTint: tint,
                                fadeTop: contentLines > visibleLines, lineSlot: Self.lineSlot,
                                appearDelay: appearDelay)
                .font(.system(size: 13, weight: .regular, design: .rounded))
                .frame(maxWidth: .infinity, alignment: .leading)
                // Only for the top fade, which may lag a frame harmlessly.
                .onGeometryChange(for: Int.self) { geo in
                    // WordFlow is n lines plus (n − 1) × 2 pt of spacing.
                    max(1, Int(((geo.size.height + 2) / Self.lineSlot).rounded()))
                } action: { contentLines = $0 }
                .padding(.bottom, Self.bottomInset)
        }
        .coordinateSpace(.named(StreamingTranscript.viewportSpace))
        .clipped()
        .padding(.top, text.isEmpty ? 0 : Self.gap)
        .opacity(text.isEmpty ? 0 : 1)
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: text.isEmpty)
        .padding(.horizontal, 2)
    }
}

/// The live preview's viewport: as tall as its content up to `maxHeight`.
/// Past that the content is pinned to the bottom, so an overflowing
/// transcript shows its newest lines and the oldest rise out of the top. Width comes from the
/// proposal; height from the content's ideal height at that width.
private struct PreviewViewport: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        let content = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height ?? 0
        return CGSize(width: width, height: min(content, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let content = subviews.first else { return }
        let height = content.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
        // Top-aligned while it fits, bottom-pinned only once it overflows.
        // Pinning to the bottom while the viewport was still springing open
        // pushed the first line up past the top edge until the spring caught
        // up — words visibly lifting at every wrap.
        let y = height > maxHeight ? bounds.maxY - height : bounds.minY
        content.place(at: CGPoint(x: bounds.minX, y: y),
                      anchor: .topLeading,
                      proposal: ProposedViewSize(width: bounds.width, height: height))
    }
}

struct RecordingDot: View {
    @State private var on = false
    var body: some View {
        // Pulse via scale + opacity, NOT an animated `.shadow(radius:)`. A
        // shadow whose radius animates forces SwiftUI to re-rasterize an
        // offscreen Metal surface every frame for the whole recording —
        // continuous render-server churn that compounds the reveal-time
        // surface-allocation stall (see dictator-stall-sample.txt). Scale and
        // opacity animate on the layer itself, no offscreen pass.
        Circle()
            .fill(Color.brandBlue)
            .frame(width: 10, height: 10)
            .scaleEffect(on ? 1.0 : 0.78)
            .opacity(on ? 1 : 0.5)
            .animation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}
