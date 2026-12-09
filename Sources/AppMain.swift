import SwiftUI
import AVFoundation

@main
struct AppMain: App {
    @StateObject private var store = ServerStore()

    init() {
        // Keeps audio alive for video playback and respects the silent switch
        // correctly for media content.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    var body: some Scene {
        WindowGroup {
            ServerListView()
                .environmentObject(store)
                .tint(Theme.accent)
                .task {
                    // Keeps the poster cache inside its budget between launches.
                    await ArtworkCache.shared.prune()
                }
        }
    }
}
