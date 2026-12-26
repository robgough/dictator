import SwiftUI

/// The recording row's level meter, which says "No sound" in the same space
/// when the mic is delivering nothing. The bars would only be flat then, and
/// keeping their slot means the HUD doesn't change size.
struct MicMeter: View {
    let silent: Bool
    let level: Float
    let tint: Color
    var barCount: Int = 28
    let height: CGFloat

    var body: some View {
        Waveform(level: level, tint: tint, barCount: barCount, height: height)
            .opacity(silent ? 0 : 1)
            .accessibilityHidden(silent)
            .overlay {
                if silent {
                    Text("No sound")
                        .font(.system(size: height >= 40 ? 13 : (height >= 20 ? 12 : 10),
                                      weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.hudOrange)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: silent)
    }
}
