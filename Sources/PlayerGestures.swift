import SwiftUI
import MediaPlayer
import AVFoundation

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

/// Device screen brightness.
///
/// `UIScreen.brightness` is the real system setting, and the change persists
/// after leaving the player — the same as every other iOS video app. An
/// earlier version restored the previous value on exit, which was wrong:
/// lowering brightness for a dark room should stay lowered.
@MainActor
enum ScreenBrightness {
    static var level: Double {
        get { Double(UIScreen.main.brightness) }
        set { UIScreen.main.brightness = CGFloat(max(0, min(1, newValue))) }
    }
}

/// Device output volume, driven through `MPVolumeView`'s slider.
///
/// `AVAudioSession.outputVolume` is read-only, so this is the standard — and
/// only — way to set system volume from an app. Keeping the (invisible) volume
/// view in the hierarchy has a second benefit: iOS suppresses its own volume
/// HUD while one is on screen, so it does not fight our indicator.
@MainActor
final class SystemVolume {
    static let shared = SystemVolume()

    /// Parked off-screen: it must be in the hierarchy to work, not visible.
    let view = MPVolumeView(frame: CGRect(x: -4000, y: -4000, width: 1, height: 1))

    private var slider: UISlider? {
        view.subviews.compactMap { $0 as? UISlider }.first
    }

    var level: Double {
        get { Double(AVAudioSession.sharedInstance().outputVolume) }
        set {
            let clamped = Float(max(0, min(1, newValue)))
            // The slider only exists once the view has been laid out.
            guard let slider else { return }
            slider.value = clamped
        }
    }
}

/// Hosts the volume view so the slider above is live.
struct SystemVolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { SystemVolume.shared.view }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
