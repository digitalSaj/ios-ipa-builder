import SwiftUI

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

    /// One engine for everything, so there is a single player UI.
    @ViewBuilder
    private var player: some View {
        let client = WebDAVClient(server: server, password: password)
        if playingItem.engine != .none,
           let url = client.authenticatedURL(forPath: playingItem.href) {
            VLCPlayerView(url: url,
                          title: context.title ?? playingItem.name,
                          fileSize: playingItem.size,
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
