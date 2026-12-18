import SwiftUI
import MediaPlayer
import AVFoundation

/// Device output volume, driven through `MPVolumeView`'s slider.
///
/// `AVAudioSession.outputVolume` is read-only, so this is the standard — and
/// only — way to set system volume from an app. Keeping the (invisible) volume
/// view in the hierarchy has a second benefit: iOS suppresses its own volume
/// HUD while one is on screen, so the hardware buttons do not throw an overlay
/// across the video.
@MainActor
final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()

    /// Reflects the device level, including hardware button presses.
    @Published var level: Double = 0

    /// Parked off-screen: it must be in the hierarchy to work, not visible.
    let view = MPVolumeView(frame: CGRect(x: -4000, y: -4000, width: 1, height: 1))

    private var observation: NSKeyValueObservation?

    private init() {
        let session = AVAudioSession.sharedInstance()
        level = Double(session.outputVolume)
        observation = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in
                guard let self else { return }
                // Ignore the echo of our own write, which would fight the drag.
                if abs(self.level - Double(value)) > 0.001 { self.level = Double(value) }
            }
        }
    }

    private var slider: UISlider? {
        view.subviews.compactMap { $0 as? UISlider }.first
    }

    /// Writes the device level. The slider only exists once laid out.
    func set(_ newValue: Double) {
        let clamped = max(0, min(1, newValue))
        level = clamped
        slider?.value = Float(clamped)
    }
}

/// Hosts the volume view so the slider above is live.
struct SystemVolumeHost: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView { SystemVolume.shared.view }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

/// Indeterminate ring drawn around the play button while buffering.
struct LoadingRing: View {
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false),
                       value: spinning)
            .onAppear { spinning = true }
    }
}
