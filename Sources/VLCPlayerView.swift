import SwiftUI
import VLCKitSPM

/// Player backed by libvlc, for containers AVFoundation cannot decode.
///
/// libvlc decodes in software, so expect noticeably more battery use and heat
/// than the AVFoundation path. That is the price of MKV on iOS.
struct VLCPlayerView: View {
    let url: URL
    let title: String

    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine = VLCEngine()
    @State private var showControls = true
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VLCVideoSurface(engine: engine)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.18)) { showControls.toggle() }
                }

            if engine.isBuffering {
                ProgressView().tint(.white).scaleEffect(1.3)
            }

            if let error = engine.errorMessage {
                errorOverlay(error)
            } else if showControls {
                controls.transition(.opacity)
            }
        }
        .statusBarHidden()
        .onAppear { engine.start(url: url) }
        .onDisappear { engine.stop() }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack {
            HStack(alignment: .top) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .white.opacity(0.25))
                }
                .accessibilityLabel("Close player")

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(title)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    Text("VLC")
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.white.opacity(0.18), in: Capsule())
                }
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            Spacer()

            VStack(spacing: 8) {
                HStack(spacing: 26) {
                    seekButton(-10, "gobackward.10")
                    Button {
                        engine.togglePlay()
                    } label: {
                        Image(systemName: engine.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 34, weight: .semibold))
                            .frame(width: 54, height: 54)
                    }
                    .accessibilityLabel(engine.isPlaying ? "Pause" : "Play")
                    seekButton(10, "goforward.10")
                }
                .foregroundStyle(.white)

                HStack(spacing: 10) {
                    Text(Self.time(engine.currentSeconds))
                    Slider(value: Binding(
                        get: { scrubbing ? scrubPosition : engine.progress },
                        set: { scrubPosition = $0 }
                    ), in: 0...1) { editing in
                        scrubbing = editing
                        if !editing { engine.seek(toFraction: scrubPosition) }
                    }
                    .tint(.white)
                    Text(Self.time(engine.totalSeconds))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 26)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea()
            )
        }
    }

    private func seekButton(_ delta: Int, _ symbol: String) -> some View {
        Button {
            engine.seek(bySeconds: delta)
        } label: {
            Image(systemName: symbol).font(.title2)
        }
        .accessibilityLabel(delta < 0 ? "Back 10 seconds" : "Forward 10 seconds")
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(.orange)
            Text("Playback failed")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
        }
        .padding(34)
    }

    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%d:%02d", m, s)
    }
}

/// UIView that libvlc renders into.
private struct VLCVideoSurface: UIViewRepresentable {
    let engine: VLCEngine

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .black
        engine.attach(to: v)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Wraps VLCMediaPlayer.
///
/// State is polled on a timer rather than taken from VLCMediaPlayerDelegate: the
/// delegate's Swift signatures have changed across VLCKit releases, and polling
/// behaves identically while staying version-proof.
@MainActor
final class VLCEngine: ObservableObject {
    @Published var isPlaying = false
    @Published var isBuffering = true
    @Published var progress: Double = 0
    @Published var currentSeconds: Double = 0
    @Published var totalSeconds: Double = 0
    @Published var errorMessage: String?

    private let player = VLCMediaPlayer()
    private var ticker: Timer?
    private var started = false

    func attach(to view: UIView) {
        player.drawable = view
    }

    func start(url: URL) {
        guard !started else { return }
        started = true

        let media = VLCMedia(url: url)
        // A larger network cache smooths playback over WebDAV, which is far
        // jumpier than a local file.
        media.addOption(":network-caching=2000")
        media.addOption(":http-reconnect")
        player.media = media
        player.play()
        isPlaying = true

        ticker = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        if player.isPlaying { player.stop() }
    }

    func togglePlay() {
        if player.isPlaying {
            player.pause()
            isPlaying = false
        } else {
            player.play()
            isPlaying = true
        }
    }

    func seek(bySeconds delta: Int) {
        let totalMs = Double(player.media?.length.intValue ?? 0)
        guard totalMs > 0 else { return }
        let currentMs = Double(player.time.intValue)
        let target = max(0, min(totalMs - 500, currentMs + Double(delta * 1000)))
        player.position = Float(target / totalMs)
    }

    func seek(toFraction f: Double) {
        player.position = Float(max(0, min(1, f)))
    }

    private func tick() {
        let state = player.state
        if state == .error {
            errorMessage = "libvlc could not open this stream. Check that the file is readable and the credentials are correct."
            isBuffering = false
            ticker?.invalidate()
            return
        }

        isPlaying = player.isPlaying
        isBuffering = (state == .buffering || state == .opening) && !player.isPlaying

        let currentMs = Double(player.time.intValue)
        let totalMs = Double(player.media?.length.intValue ?? 0)
        currentSeconds = currentMs / 1000
        totalSeconds = totalMs / 1000
        progress = totalMs > 0 ? min(1, currentMs / totalMs) : Double(player.position)
    }
}
