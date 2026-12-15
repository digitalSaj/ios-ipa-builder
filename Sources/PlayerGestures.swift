import SwiftUI

/// What a vertical drag on the video is adjusting.
enum VerticalAdjust: Equatable {
    case volume(Double)
    case brightness(Double)

    var value: Double {
        switch self {
        case .volume(let v), .brightness(let v): return v
        }
    }

    var label: String {
        switch self {
        case .volume:     return "Volume"
        case .brightness: return "Brightness"
        }
    }

    /// Symbol reflects the level, so the icon alone reads at a glance.
    var symbol: String {
        switch self {
        case .volume(let v):
            if v <= 0.001 { return "speaker.slash.fill" }
            if v < 0.33 { return "speaker.wave.1.fill" }
            if v < 0.66 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness(let v):
            return v < 0.5 ? "sun.min.fill" : "sun.max.fill"
        }
    }
}

/// Centre overlay for volume and brightness drags.
struct AdjustIndicator: View {
    let adjust: VerticalAdjust

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: adjust.symbol)
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))

            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                GeometryReader { geo in
                    Capsule()
                        .fill(.white)
                        .frame(width: max(2, geo.size.width * adjust.value))
                }
            }
            .frame(width: 130, height: 4)

            Text("\(Int(adjust.value * 100))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 22)
        .glassPanel(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .allowsHitTesting(false)
    }
}

/// Screen brightness, restored when playback ends.
///
/// Changing brightness is a system-wide side effect, so the value in use when
/// the player opened is put back on exit rather than left applied to the rest
/// of the phone.
@MainActor
final class BrightnessController {
    private var original: CGFloat?

    var level: Double {
        get { Double(UIScreen.main.brightness) }
        set {
            if original == nil { original = UIScreen.main.brightness }
            UIScreen.main.brightness = CGFloat(max(0, min(1, newValue)))
        }
    }

    func restore() {
        if let original { UIScreen.main.brightness = original }
        original = nil
    }
}
