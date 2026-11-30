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

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                PlayerContainer(player: player, gravity: scaleMode.videoGravity)
                    .ignoresSafeArea()
            } else if let failure {
                failureView(failure)
            } else {
                ProgressView()
                    .tint(.white)
            }
        }
        .statusBarHidden()
        .onAppear(perform: start)
        .onDisappear {
            player?.pause()
            player = nil
        }
        .overlay(alignment: .top) {
            if failure == nil {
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
            }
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

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let c = AVPlayerViewController()
        c.player = player
        c.allowsPictureInPicturePlayback = true
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.videoGravity = gravity
        return c
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player { controller.player = player }
        if controller.videoGravity != gravity { controller.videoGravity = gravity }
    }
}
