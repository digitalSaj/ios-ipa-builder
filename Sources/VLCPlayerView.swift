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
    @AppStorage(VideoScaleMode.storageKey) private var scaleMode: VideoScaleMode = .fill
    @StateObject private var engine = VLCEngine()
    @State private var showControls = true
    @State private var scrubbing = false
    @State private var scrubPosition: Double = 0
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VLCVideoSurface(engine: engine)
                .ignoresSafeArea()

            // Full-screen tap catcher beneath the controls, so a tap anywhere
            // that isn't a button toggles the chrome.
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture {
                    if showControls { hideControls() } else { revealControls() }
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
        .onAppear {
            engine.scaleMode = scaleMode
            engine.start(url: url)
            scheduleAutoHide()
        }
        .onDisappear {
            hideTask?.cancel()
            engine.stop()
        }
        .onChange(of: scaleMode) { newValue in
            engine.scaleMode = newValue
            revealControls()
        }
        .onChange(of: engine.isPlaying) { playing in
            // Controls stay put while paused — that is when you want them.
            if playing { scheduleAutoHide() } else { revealControls() }
        }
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

                ScaleModeMenu(mode: $scaleMode)
                    .padding(.leading, 10)
            }
            .padding(.horizontal, 18)
            .padding(.top, 14)

            Spacer()

            VStack(spacing: 8) {
                HStack(spacing: 26) {
                    seekButton(-10, "gobackward.10")
                    Button {
                        engine.togglePlay()
                        revealControls()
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
            revealControls()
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

    // MARK: - Auto-hide

    private func revealControls() {
        withAnimation(.easeInOut(duration: 0.18)) { showControls = true }
        scheduleAutoHide()
    }

    private func hideControls() {
        hideTask?.cancel()
        withAnimation(.easeInOut(duration: 0.25)) { showControls = false }
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard engine.isPlaying, engine.errorMessage == nil else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) { showControls = false }
        }
    }

    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%d:%02d", m, s)
    }
}

/// Clipping container holding the view libvlc renders into.
///
/// The inner view carries the scale transform; the outer view clips it. Doing
/// this in UIKit rather than with SwiftUI's .clipped() avoids any dependence on
/// modifier ordering against .ignoresSafeArea().
final class VLCContainerView: UIView {
    let inner = UIView()
    var onLayout: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        backgroundColor = .black
        inner.backgroundColor = .black
        addSubview(inner)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A transform must be cleared before setting frame, then reapplied.
        let saved = inner.transform
        inner.transform = .identity
        inner.frame = bounds
        inner.transform = saved
        onLayout?()
    }
}

private struct VLCVideoSurface: UIViewRepresentable {
    let engine: VLCEngine

    func makeUIView(context: Context) -> VLCContainerView {
        let container = VLCContainerView()
        engine.attach(to: container)
        return container
    }

    func updateUIView(_ uiView: VLCContainerView, context: Context) {}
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
    private weak var container: VLCContainerView?
    private var scaleApplied = false
    private var applyingScale = false

    var scaleMode: VideoScaleMode = .fill {
        didSet {
            guard oldValue != scaleMode else { return }
            scaleApplied = false
            applyScale(animated: true)
        }
    }

    func attach(to view: VLCContainerView) {
        container = view
        player.drawable = view.inner
        // Re-fit on rotation. Hops to the main actor rather than reaching into
        // isolated state from the nonisolated layout callback.
        view.onLayout = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.scaleApplied = false
                self.applyScale(animated: false)
            }
        }
    }

    /// libvlc always letterboxes the frame inside its drawable view, so scaling
    /// has to happen on the view itself. The parent clips the overflow.
    func applyScale(animated: Bool = false) {
        guard !applyingScale, let container else { return }
        let view = container.inner
        let box = container.bounds.size
        let video = player.videoSize
        guard box.width > 1, box.height > 1, video.width > 1, video.height > 1 else { return }

        // Size libvlc actually renders the frame at inside the view.
        let fitScale = min(box.width / video.width, box.height / video.height)
        let fitted = CGSize(width: video.width * fitScale, height: video.height * fitScale)
        guard fitted.width > 1, fitted.height > 1 else { return }

        let sx = box.width / fitted.width
        let sy = box.height / fitted.height

        let transform: CGAffineTransform
        switch scaleMode {
        case .fit:
            transform = .identity
        case .fill:
            let s = max(sx, sy)
            transform = CGAffineTransform(scaleX: s, y: s)
        case .stretch:
            transform = CGAffineTransform(scaleX: sx, y: sy)
        }

        // Guards against layoutSubviews -> applyScale -> transform -> layoutSubviews.
        applyingScale = true
        if animated {
            UIView.animate(withDuration: 0.2) { view.transform = transform }
        } else {
            view.transform = transform
        }
        applyingScale = false
        scaleApplied = true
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

        // videoSize is only populated once decoding starts.
        if !scaleApplied { applyScale() }

        let currentMs = Double(player.time.intValue)
        let totalMs = Double(player.media?.length.intValue ?? 0)
        currentSeconds = currentMs / 1000
        totalSeconds = totalMs / 1000
        progress = totalMs > 0 ? min(1, currentMs / totalMs) : Double(player.position)
    }
}
