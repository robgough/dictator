import SwiftUI

/// The large island's level meter, which names the mic in the same space when
/// it's delivering nothing. The compact styles have less room, so theirs takes
/// the mode's space too (`CompactHUDContent`).
struct MicMeter: View {
    let silentMic: String?
    let level: Float
    let tint: Color
    let height: CGFloat

    var body: some View {
        Waveform(level: level, tint: tint, height: height)
            .opacity(silentMic == nil ? 1 : 0)
            .accessibilityHidden(silentMic != nil)
            .overlay(alignment: .leading) {
                if let silentMic {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No sound from")
                        Text(silentMic).truncationMode(.middle)
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.hudOrange)
                    .lineLimit(1)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: silentMic)
    }
}
