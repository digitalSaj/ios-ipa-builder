import SwiftUI
import AVKit

/// Chooses the engine for a file and hands off. Streams directly from the
/// server — nothing is downloaded first, so playback starts as soon as enough
/// data arrives.
struct PlayerRouter: View {
    let server: WebDAVServer
    let password: String
    let item: WebDAVItem
    /// Playable siblings in display order, for auto-play. Empty disables it.
    var queue: [WebDAVItem] = []

    @Environment(\.dismiss) private var dismiss
    @AppStorage(ResumeBehavior.storageKey) private var resumeBehavior: ResumeBehavior = .ask
    @AppStorage("autoPlayNext") private var autoPlayNext = true
    @State private var decided = false
    @State private var startAt: Double = 0
    @State private var current: WebDAVItem?

    private var playingItem: WebDAVItem { current ?? item }
    private var context: PlaybackContext { PlaybackContext(server: server, item: playingItem) }

    /// The next playable sibling after the one on screen.
    private var nextItem: WebDAVItem? {
        guard autoPlayNext,
              let i = queue.firstIndex(where: { $0.href == playingItem.href }),
              i + 1 < queue.count else { return nil }
        return queue[i + 1]
    }

    /// Called when a file plays to its end.
    private func advance() {
        // Finishing counts as watched even if the last 5% was skipped.
        PlaybackStore.shared.setWatched(true, context: context)
        guard let next = nextItem else {
            dismiss()
            return
        }
        // No resume prompt mid-binge: pick up any saved position silently.
        let nextContext = PlaybackContext(server: server, item: next)
        let saved = PlaybackStore.shared.record(forKey: nextContext.fileKey)
        startAt = (saved?.isResumable ?? false) ? saved!.fraction : 0
        decided = true
        current = next
    }

    private var saved: PlaybackRecord? {
        let record = PlaybackStore.shared.record(forKey: context.fileKey)
        return (record?.isResumable ?? false) ? record : nil
    }

    var body: some View {
        Group {
            if let saved, !decided, resumeBehavior == .ask {
                ResumePrompt(record: saved,
                             choose: { resume in
                                 startAt = resume ? saved.fraction : 0
                                 decided = true
                             },
                             cancel: { dismiss() })
            } else {
                player
            }
        }
        .onAppear {
            guard !decided else { return }
            switch resumeBehavior {
            case .ask:     break
            case .resume:  startAt = saved?.fraction ?? 0; decided = true
            case .restart: startAt = 0; decided = true
            }
        }
    }

    @ViewBuilder
    private var player: some View {
        switch playingItem.engine {
        case .native:
            NativePlayerView(server: server, password: password,
                             item: playingItem, context: context,
                             startAt: startAt, onEnded: advance)
            .id(playingItem.href)
        case .vlc:
            vlcPlayer
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder
    private var vlcPlayer: some View {
        let client = WebDAVClient(server: server, password: password)
        if let url = client.authenticatedURL(forPath: playingItem.href) {
            VLCPlayerView(url: url, title: playingItem.name,
                          context: context, startAt: startAt, onEnded: advance)
                .id(playingItem.href)
        } else {
            Color.black.ignoresSafeArea()
                .overlay(Text("Invalid file URL").foregroundStyle(.white))
        }
    }
}

/// Asked once per file, before playback starts.
private struct ResumePrompt: View {
    let record: PlaybackRecord
    let choose: (Bool) -> Void
    /// Leaving without deciding — the player should not have been opened.
    let cancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 20) {
                Text(record.title ?? record.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)

                VStack(spacing: 6) {
                    ProgressView(value: record.fraction)
                        .tint(Theme.accent)
                        .frame(maxWidth: 260)
                    Text("Stopped at \(Self.time(record.seconds)) of \(Self.time(record.duration))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                }

                HStack(spacing: 12) {
                    Button { choose(false) } label: {
                        Label("Start over", systemImage: "gobackward")
                            .padding(.horizontal, 14).padding(.vertical, 11)
                    }
                    .foregroundStyle(.white)
                    .background(.white.opacity(0.14), in: Capsule())

                    Button { choose(true) } label: {
                        Label("Resume", systemImage: "play.fill")
                            .fontWeight(.semibold)
                            .padding(.horizontal, 18).padding(.vertical, 11)
                    }
                    .foregroundStyle(.white)
                    .background(Theme.accentGradient, in: Capsule())
                }
            }
            .padding(28)
        }
        .overlay(alignment: .topLeading) {
            Button(action: cancel) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("Back")
            .padding(.leading, 16)
            .padding(.top, 14)
        }
        // A full-screen cover has no interactive dismiss of its own, so the
        // familiar swipe-from-left-to-go-back is wired up by hand.
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    let horizontal = value.translation.width
                    let vertical = abs(value.translation.height)
                    if horizontal > 70, vertical < horizontal { cancel() }
                }
        )
    }

    private static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let t = Int(seconds), h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%d:%02d", m, s)
    }
}

/// AVFoundation path: hardware decoding, AirPlay, Picture-in-Picture.
struct NativePlayerView: View {
    let server: WebDAVServer
    let password: String
    let item: WebDAVItem
    var context: PlaybackContext?
    var startAt: Double = 0
    var onEnded: (() -> Void)? = nil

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
            saveProgress()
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

    private func saveProgress() {
        guard let context, let player,
              let duration = player.currentItem?.duration.seconds,
              duration.isFinite, duration > 0 else { return }
        let seconds = player.currentTime().seconds
        guard seconds.isFinite, seconds > 0 else { return }

        PlaybackStore.shared.update(
            PlaybackRecord(fileKey: context.fileKey, serverID: context.serverID,
                           href: context.href, name: context.name,
                           mediaKey: context.mediaKey, imdbID: context.imdbID,
                           title: context.title, seconds: seconds,
                           duration: duration, updatedAt: Date()))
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

        if startAt > 0 {
            // Duration is unknown until the asset loads, so seek once it is.
            Task { @MainActor in
                for _ in 0..<40 {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    let duration = playerItem.duration.seconds
                    if duration.isFinite, duration > 0 {
                        await p.seek(to: CMTime(seconds: duration * startAt, preferredTimescale: 600))
                        return
                    }
                }
            }
        }

        // Periodic progress save; 5s is frequent enough to lose nothing useful.
        p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1),
                                  queue: .main) { _ in
            saveProgress()
        }

        observeFailure(playerItem)
        observeEnd(playerItem)
    }

    private func observeEnd(_ playerItem: AVPlayerItem) {
        NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: playerItem,
            queue: .main
        ) { _ in
            saveProgress()
            onEnded?()
        }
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
