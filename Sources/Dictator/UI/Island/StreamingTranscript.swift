import AppKit
import SwiftUI

/// Word-by-word animated transcript for the realtime dictation preview.
///
/// The dictation engine re-transcribes the WHOLE audio buffer roughly every
/// 700 ms, so on each snapshot most words are unchanged while a handful at the
/// live edge get revised. Rendering one flat string meant every snapshot
/// hard-cut the changed words and, whenever a word's width changed, shoved the
/// rest of the line sideways — the "jumpy/jittery" feel.
///
/// Here each word is its own identified view in a wrapping flow, so SwiftUI can
/// animate every adjustment individually:
///   • a word that survives a snapshot keeps its identity and SLIDES to its new
///     position when the line reflows (it never flashes),
///   • a word that's revised changes in place, without leaving the line,
///   • a freshly-spoken word fades in at the end.
/// Only what actually changed moves, so the bulk of the text sits still.
///
/// The last `liveEdge` words are the ones the next re-decode may still revise,
/// so they're drawn dimmer and brighten as they settle — the transcript visibly
/// firming up behind the speaker. With `fadeTop`, words fade as they rise into
/// the top line of a scrolled view, rather than being cut off at a hard edge.
///
/// Owns its text colour; callers style the font (it's read from the
/// environment by the inner word views).
struct StreamingTranscript: View {
    let target: String
    var caretTint: Color = .secondary
    /// Whether the enclosing viewport has overflowed, so the top line is
    /// the one leaving.
    var fadeTop: Bool = false
    /// Height of one line, for the top fade.
    var lineSlot: CGFloat = 17
    var liveEdge: Int = 3
    /// Seconds a new word stays hidden before it fades in. In a container
    /// that grows UPWARD (the pill), a wrap slides every line up by one, and
    /// a new word is placed at its final spot at once — which, until the
    /// slide finishes, is where the old line still is, so the two overlapped
    /// for a moment. The islands grow downward and pass 0.
    ///
    /// The word is inserted at once, invisible, and revealed later, rather
    /// than given a delayed insertion transition: a word still inside its
    /// transition doesn't take part in the reflow spring — it jumps to each
    /// new position — so a delayed transition made the newest words leap
    /// ahead of their line at every wrap.
    var appearDelay: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tokens: [Token] = []
    @State private var nextID = 0
    @State private var cursorOn = true
    /// Tokens with an id below this are visible (see `appearDelay`).
    @State private var revealedBelow = 0

    private struct Token: Identifiable, Equatable {
        let id: Int
        var text: String
    }

    /// Old fades out fast so the slot clears; new fades in a touch slower so it
    /// reads as settling rather than snapping. Survivors slide on a gentle
    /// spring when the line reflows.
    /// New words also rise a few points into place as they fade up — offset
    /// and opacity only (no blur: see HUDMotion.swift).
    private static let appear = AnyTransition.opacity.combined(with: .offset(y: 4))
        .animation(.spring(response: 0.34, dampingFraction: 0.82))
    private static let vanish = AnyTransition.opacity.animation(.easeIn(duration: 0.12))
    private static let reflow = Animation.spring(response: 0.32, dampingFraction: 0.9)

    var body: some View {
        let count = tokens.count, edge = liveEdge
        let fade = fadeTop, slot = lineSlot
        let held = appearDelay > 0 && !reduceMotion, revealed = revealedBelow
        WordFlow(spacingX: 3.5, lineSpacing: 2) {
            ForEach(Array(tokens.enumerated()), id: \.element.id) { index, token in
                let alpha = Self.edgeOpacity(age: count - 1 - index, edge: edge)
                let hidden = held && token.id >= revealed
                Text(token.text)
                    // Brightness as layer opacity, carried by whatever
                    // transaction changed it (the reflow spring, or the
                    // reveal's). Animating it as the text's colour, under
                    // any animation of its own, made the live-edge words
                    // re-render rather than slide: at each wrap in the pill,
                    // which grows upward, they jumped ahead of their line.
                    .foregroundStyle(.primary)
                    // Hidden is 0.001, not 0: a fully transparent word drops
                    // out of the display list, so a wrap that starts while
                    // it's held doesn't slide it, and it fades in at its
                    // final spot ahead of the line still on its way up.
                    // A revised word swaps, with no crossfade: that drew the
                    // old and new spellings on top of each other.
                    .contentTransition(.identity)
                    .opacity(hidden ? 0.001 : alpha)
                    // The word moves as one with its line. Without this, new
                    // text is drawn straight at its final spot, so a word
                    // revised during a wrap left its line behind.
                    .geometryGroup()
                    // Opacity from the word's place in the scroll viewport:
                    // a layer property, so it costs no offscreen pass (unlike
                    // a gradient mask over the whole view).
                    .visualEffect { content, geometry in
                        content.opacity(fade ? Self.topFade(maxY: geometry.frame(in: .named(Self.viewportSpace)).maxY, slot: slot) : 1)
                    }
                    .transition(.asymmetric(insertion: held ? .identity : Self.appear, removal: Self.vanish))
            }
            // A thin caret in the capture's colour, which doubles as the
            // "listening" placeholder before any words land. Blinked via alpha
            // so it never changes the layout; steady under Reduce Motion.
            Capsule()
                .fill(caretTint)
                .frame(width: 2, height: lineSlot - 4)
                .opacity(cursorOn ? 0.9 : 0.15)
                .animation(.easeInOut(duration: 0.25), value: cursorOn)
                .padding(.top, 2)
        }
        .onAppear {
            tokens = Self.tokenize(target, from: 0)
            nextID = tokens.count
            revealedBelow = nextID
        }
        .onChange(of: target) { _, new in retarget(to: new) }
        .task(id: reduceMotion) {
            guard !reduceMotion else { cursorOn = true; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(530))
                cursorOn.toggle()
            }
        }
    }

    /// Settled words 0.92; the live edge grades down to 0.45 at the newest.
    static func edgeOpacity(age: Int, edge: Int) -> Double {
        age >= edge ? 0.92 : 0.45 + 0.47 * Double(age) / Double(max(1, edge))
    }

    /// The coordinate space the clipping viewport around the transcript
    /// declares (`InterimPreview`), so each word's fade is measured from the
    /// viewport's top edge.
    nonisolated static let viewportSpace = "interim-preview-viewport"

    /// 1 for a word whose bottom is a line and a half or more below the top
    /// of the viewport, falling to 0.12 as it rises out.
    nonisolated static func topFade(maxY: CGFloat, slot: CGFloat) -> Double {
        min(1, max(0.12, Double((maxY - 2) / (slot * 1.5))))
    }

    private static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
    }

    private static func tokenize(_ s: String, from startID: Int) -> [Token] {
        words(s).enumerated().map { Token(id: startID + $0.offset, text: $0.element) }
    }

    private func retarget(to new: String) {
        let newWords = Self.words(new)
        let oldWords = tokens.map(\.text)

        guard !reduceMotion else {
            tokens = Self.tokenize(new, from: nextID)
            nextID += newWords.count
            return
        }

        // Words that survive keep their identity, so they only ever slide; a
        // revised word swaps its text in place; only extra words are new.
        let kept = TranscriptAlignment.sources(old: oldWords, new: newWords)
        var result: [Token] = []
        for (word, source) in zip(newWords, kept) {
            if let source {
                result.append(Token(id: tokens[source].id, text: word))
            } else {
                result.append(Token(id: nextID, text: word))
                nextID += 1
            }
        }

        withAnimation(Self.reflow) {
            tokens = result
        }
        // Not cancelled by the next snapshot: re-decodes can land faster
        // than the delay, and each reveal only ever moves the line forward.
        if appearDelay > 0 {
            let upTo = nextID, delay = appearDelay
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                guard upTo > revealedBelow else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                    revealedBelow = upTo
                }
            }
        }
    }
}

/// Minimal left-to-right wrapping layout — one slot per word, wrapping to the
/// next line when the next word won't fit. Because it reports its final size
/// immediately (only subview *positions* animate), the enclosing ScrollView can
/// pin the bottom correctly while words slide into place.
private struct WordFlow: Layout {
    var spacingX: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .greatestFiniteMagnitude
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacingX
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x)
        }
        let width = proposal.width ?? widest
        return CGSize(width: width, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            sub.place(
                at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacingX
            lineHeight = max(lineHeight, size.height)
        }
    }
}
