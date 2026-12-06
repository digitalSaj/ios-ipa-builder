import SwiftUI
import AVKit

/// Chooses the engine for a file and hands off. Streams directly from the
/// server — nothing is downloaded first, so playback starts as soon as enough
/// data arrives.
struct PlayerRouter: View {
    let server: WebDAVServer
    let password: String
    let item: WebDAVItem

    var body: some View {
        switch item.engine {
        case .native:
            NativePlayerView(server: server, password: password, item: item)
        case .vlc:
            vlcPlayer
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder
    private var vlcPlayer: some View {
        let client = WebDAVClient(server: server, password: password)
        if let url = client.authenticatedURL(forPath: item.href) {
            VLCPlayerView(url: url, title: item.name)
        } else {
            Color.black.ignoresSafeArea()
                .overlay(Text("Invalid file URL").foregroundStyle(.white))
        }
    }
}

/// AVFoundation path: hardware decoding, AirPlay, Picture-in-Picture.
struct NativePlayerView: View {
    let server: WebDAVServer
    let password: String
    let item: WebDAVItem

    @Environment(\.dismiss) private var dismiss
    @AppStorage(VideoScaleMode.storageKey) private var scaleMode: VideoScaleMode = .fill
    @State private var player: AVPlayer?
    @State private var failure: String?
    @State private var showChrome = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                PlayerContainer(player: player,
                                gravity: scaleMode.videoGravity,
                                onTap: { toggleChrome() })
                    .ignoresSafeArea()
            } else if let failure {
                failureView(failure)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .statusBarHidden()
        .onAppear {
            start()
            scheduleHideChrome()
        }
        .onDisappear {
            hideTask?.cancel()
            player?.pause()
            player = nil
        }
        .overlay(alignment: .top) {
            if failure == nil, showChrome {
                HStack {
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

                    ScaleModeMenu(mode: $scaleMode)
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .transition(.opacity)
            }
        }
        .onChange(of: scaleMode) { _ in revealChrome() }
    }

    // MARK: - Chrome auto-hide
    //
    // Mirrors AVPlayerViewController's own behaviour so the two stay roughly in
    // step: its controls and these buttons appear and disappear together.

    private func toggleChrome() {
        if showChrome {
            hideTask?.cancel()
            withAnimation(.easeInOut(duration: 0.25)) { showChrome = false }
        } else {
            revealChrome()
        }
    }

    private func revealChrome() {
        withAnimation(.easeInOut(duration: 0.18)) { showChrome = true }
        scheduleHideChrome()
    }

    private func scheduleHideChrome() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.25)) { showChrome = false }
        }
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundStyle(.white.opacity(0.7))
            Text("Can't play this file")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text(message)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
            Button("Close") { dismiss() }
                .buttonStyle(.borderedProminent)
                .padding(.top, 6)
        }
        .padding(34)
    }

    private func start() {
        let client = WebDAVClient(server: server, password: password)
        guard let url = client.url(forPath: item.href) else {
            failure = "The file path couldn't be turned into a valid URL."
            return
        }

        if server.allowUntrustedCertificate && server.scheme == .https {
            // AVFoundation does its own TLS outside URLSession, so the per-server
            // trust override cannot reach it.
            failure = "AVPlayer can't bypass certificate validation. Use HTTP, or install a valid certificate on the server."
            return
        }

        // Undocumented but long-standing key; it is the only practical way to put
        // Basic auth on AVPlayer's own HTTP requests.
        var options: [String: Any] = [:]
        let headers = client.authHeaders
        if !headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = headers
        }

        let asset = AVURLAsset(url: url, options: options)
        let playerItem = AVPlayerItem(asset: asset)
        let p = AVPlayer(playerItem: playerItem)
        p.allowsExternalPlayback = true
        player = p
        p.play()

        observeFailure(playerItem)
    }

    private func observeFailure(_ playerItem: AVPlayerItem) {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { note in
            let err = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            failure = err?.localizedDescription ?? "The server stream ended unexpectedly."
        }

        // AVPlayerItem reports an unplayable container by moving to .failed.
        Task { @MainActor in
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if playerItem.status == .failed {
                    failure = playerItem.error?.localizedDescription
                        ?? "This file's format or codec isn't supported by iOS."
                    return
                }
                if playerItem.status == .readyToPlay { return }
            }
        }
    }
}

/// AVPlayerViewController gives the real system controls — scrubbing, PiP,
/// AirPlay and subtitle selection — which SwiftUI's VideoPlayer does not expose.
private struct PlayerContainer: UIViewControllerRepresentable {
    let player: AVPlayer
    let gravity: AVLayerVideoGravity
    let onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    /// Recognises taps *alongside* AVPlayerViewController's own gestures rather
    /// than instead of them, so its controls keep working normally.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private let onTap: () -> Void
        init(onTap: @escaping () -> Void) { self.onTap = onTap }

        @objc func handleTap() { onTap() }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController()
        c.player = player
        c.allowsPictureInPicturePlayback = true
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.videoGravity = gravity

        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap))
        tap.delegate = context.coordinator
        // Must not swallow the touch, or AVKit's controls stop responding.
        tap.cancelsTouchesInView = false
        c.view.addGestureRecognizer(tap)
        return c
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
        if controller.videoGravity != gravity { controller.videoGravity = gravity }
    }
}
