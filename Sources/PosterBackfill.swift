import Foundation
import SwiftUI

/// Fills in posters for folders that do not have one yet.
///
/// Deliberately slow. Two different services are being used and neither should
/// notice us: the WebDAV server is someone's NAS, and TVmaze bans by IP. So the
/// work is strictly serial, one folder at a time, with a pause between folders
/// on top of the global rate limiter the artwork calls already pass through.
///
/// The folder's own name is tried first, which costs one metadata call and
/// touches the WebDAV server not at all. Only if that fails do we list the
/// folder to find a file inside it — so a well-named library finishes without
/// a single extra request to the server.
@MainActor
final class PosterBackfill: ObservableObject {
    static let shared = PosterBackfill()

    @Published private(set) var isRunning = false
    @Published private(set) var total = 0
    @Published private(set) var processed = 0
    @Published private(set) var found = 0
    @Published private(set) var currentName = ""
    @Published private(set) var finishedMessage: String?

    /// Pause between folders, on top of per-request limiting.
    private let gapBetweenFolders: TimeInterval = 1.5
    /// Extra pause after listing a folder, to be kind to the server.
    private let gapAfterListing: TimeInterval = 0.6

    private var task: Task<Void, Never>?

    var progress: Double {
        total > 0 ? Double(processed) / Double(total) : 0
    }

    func clearFinished() {
        finishedMessage = nil
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    func start(server: WebDAVServer, password: String, folders: [WebDAVItem], folderScope: String) {
        guard !isRunning, !folders.isEmpty else { return }
        isRunning = true
        processed = 0
        found = 0
        total = folders.count
        finishedMessage = nil
        currentName = ""

        task = Task { [weak self] in
            guard let self else { return }
            await self.run(server: server, password: password,
                           folders: folders, folderScope: folderScope)
        }
    }

    private func run(server: WebDAVServer, password: String,
                     folders: [WebDAVItem], folderScope: String) async {
        let client = WebDAVClient(server: server, password: password)

        for folder in folders {
            if Task.isCancelled { break }
            currentName = folder.name

            let folderID = "\(server.id.uuidString)|\(folder.href)"

            // Already covered — a sibling may have filled it in meanwhile.
            if await ArtworkCache.shared.folderPoster(folder: folderID,
                                                      folderName: folder.name) != nil {
                processed += 1
                continue
            }

            var resolved = await resolveByName(folder.name)

            // Only disturb the server when the name alone was not enough.
            if !resolved {
                resolved = await resolveByContents(client: client,
                                                   folder: folder,
                                                   folderID: folderID)
            }

            if resolved { found += 1 }
            processed += 1

            // Refresh the visible thumbnails periodically rather than per item.
            if found > 0, processed % 3 == 0 { bumpArtworkVersion() }

            if Task.isCancelled { break }
            try? await Task.sleep(nanoseconds: UInt64(gapBetweenFolders * 1_000_000_000))
        }

        bumpArtworkVersion()
        finishedMessage = Task.isCancelled
            ? "Stopped — \(found) of \(processed) matched"
            : "Done — \(found) of \(processed) matched"
        isRunning = false
        task = nil
    }

    /// Tries the folder's own name. No WebDAV traffic at all.
    private func resolveByName(_ name: String) async -> Bool {
        let parsed = MediaNameParser.parse(name)
        guard !parsed.queryKey.isEmpty else { return false }
        return await ArtworkService.shared.info(for: parsed).image != nil
    }

    /// Lists the folder and resolves from the first video inside it.
    private func resolveByContents(client: WebDAVClient,
                                   folder: WebDAVItem,
                                   folderID: String) async -> Bool {
        guard let items = try? await client.list(path: folder.href) else { return false }
        try? await Task.sleep(nanoseconds: UInt64(gapAfterListing * 1_000_000_000))

        // One representative file is enough; the rest of the folder shares it.
        guard let candidate = items.first(where: { !$0.isDirectory && $0.kind == .video })
        else { return false }

        let parsed = MediaNameParser.parse(candidate.name)
        guard !parsed.queryKey.isEmpty else { return false }
        guard await ArtworkService.shared.info(for: parsed).image != nil else { return false }

        await ArtworkCache.shared.rememberFolderPoster(folder: folderID,
                                                       key: parsed.queryKey)
        return true
    }

    private func bumpArtworkVersion() {
        let v = UserDefaults.standard.integer(forKey: MatchOverrides.versionKey)
        UserDefaults.standard.set(v &+ 1, forKey: MatchOverrides.versionKey)
    }
}
