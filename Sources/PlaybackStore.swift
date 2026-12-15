import Foundation
import CryptoKit

enum ResumeBehavior: String, CaseIterable, Identifiable {
    case ask, resume, restart

    static let storageKey = "resumeBehavior"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .ask:     return "Ask me"
        case .resume:  return "Resume automatically"
        case .restart: return "Always start from the beginning"
        }
    }
}

/// Everything needed to resume a file and show it in Recently Played.
struct PlaybackRecord: Codable, Identifiable, Equatable {
    var fileKey: String
    var serverID: UUID
    var href: String
    var name: String
    /// Artwork lookup key, so the poster comes from the existing cache.
    var mediaKey: String
    var imdbID: String?
    var title: String?
    var seconds: Double
    var duration: Double
    var updatedAt: Date
    /// Explicit user choice; nil means "infer from progress".
    var watchedFlag: Bool? = nil

    var id: String { fileKey }

    var fraction: Double {
        guard duration > 1 else { return 0 }
        return min(1, max(0, seconds / duration))
    }

    /// Near the end counts as watched — offering to resume the closing credits
    /// is worse than just starting over.
    var isFinished: Bool { fraction >= 0.95 }

    /// A manual mark always wins over inferred progress.
    var isWatched: Bool { watchedFlag ?? isFinished }

    /// Below 30 seconds there is nothing meaningful to return to.
    var isResumable: Bool { seconds > 30 && !isFinished && watchedFlag != true }

    var item: WebDAVItem {
        WebDAVItem(href: href, name: name, isDirectory: false,
                   size: nil, contentType: nil, modified: nil)
    }
}

/// Resume positions and recent history.
///
/// **Positions key on the file, not the title.** Keying on an IMDb id would
/// make every episode of a series share one position, so finishing episode 1
/// would offer to drop you 40 minutes into episode 2. The IMDb id is kept
/// alongside for artwork and identification, but the file is the unit of
/// playback.
///
/// Stored in Application Support, not Caches: this is user data that must not
/// be purged under storage pressure, and it is included in device backups.
@MainActor
final class PlaybackStore: ObservableObject {
    static let shared = PlaybackStore()

    @Published private(set) var records: [PlaybackRecord] = []

    private let limit = 400
    private let fileURL: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        fileURL = base.appendingPathComponent("playback.json")
        load()
    }

    nonisolated static func fileKey(serverID: UUID, href: String) -> String {
        let data = Data("\(serverID.uuidString)|\(href)".utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([PlaybackRecord].self, from: data)
        else { return }
        records = decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func record(forKey key: String) -> PlaybackRecord? {
        records.first { $0.fileKey == key }
    }

    func update(_ record: PlaybackRecord) {
        if let i = records.firstIndex(where: { $0.fileKey == record.fileKey }) {
            records[i] = record
        } else {
            records.append(record)
        }
        records.sort { $0.updatedAt > $1.updatedAt }
        if records.count > limit { records.removeLast(records.count - limit) }
        persist()
    }

    /// Marks watched or unwatched, creating a record for files never opened.
    func setWatched(_ watched: Bool, context: PlaybackContext) {
        var record = record(forKey: context.fileKey)
            ?? PlaybackRecord(fileKey: context.fileKey, serverID: context.serverID,
                              href: context.href, name: context.name,
                              mediaKey: context.mediaKey, imdbID: context.imdbID,
                              title: context.title, seconds: 0, duration: 0,
                              updatedAt: Date())
        record.watchedFlag = watched
        // Unwatching should also clear a stale resume point.
        if !watched { record.seconds = 0 }
        record.updatedAt = Date()
        update(record)
    }

    func isWatched(key: String) -> Bool {
        record(forKey: key)?.isWatched ?? false
    }

    func remove(_ key: String) {
        records.removeAll { $0.fileKey == key }
        persist()
    }

    func clearAll() {
        records.removeAll()
        persist()
    }

    /// Most recent first. Finished items stay — rewatching is normal — but
    /// anything whose server has been deleted is dropped.
    func recent(limit count: Int, servers: [WebDAVServer]) -> [PlaybackRecord] {
        let ids = Set(servers.map(\.id))
        return records
            .filter { ids.contains($0.serverID) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .prefix(count)
            .map { $0 }
    }
}

/// Identifies the file being played, so the player can save progress.
struct PlaybackContext {
    var serverID: UUID
    var href: String
    var name: String
    var mediaKey: String
    var imdbID: String?
    var title: String?

    var fileKey: String { PlaybackStore.fileKey(serverID: serverID, href: href) }

    init(server: WebDAVServer, item: WebDAVItem) {
        serverID = server.id
        href = item.href
        name = item.name
        let parsed = MediaNameParser.parse(item.name)
        mediaKey = parsed.queryKey
        let match = MatchOverrides.match(for: parsed.queryKey)
        imdbID = match?.imdbID
        title = match?.title ?? parsed.title
    }
}
