import Foundation
import UIKit
import CryptoKit

/// Two-tier cache for poster art: NSCache in memory, files on disk.
///
/// Disk lives in **Caches**, not Documents, for three reasons: iOS may purge it
/// under storage pressure (correct, since everything here is re-fetchable), it
/// is excluded from iCloud backup automatically, and Apple rejects apps that
/// fill Documents with regenerable data.
///
/// Misses are cached too. Plenty of files will never match anything, and without
/// negative caching every folder visit would re-query the network for them.
actor ArtworkCache {
    static let shared = ArtworkCache()

    /// Metadata sidecar stored next to each image.
    struct Entry: Codable {
        var found: Bool
        var title: String? = nil
        var year: Int? = nil
        /// Episode name, when this entry is for a single episode.
        var episodeTitle: String? = nil
        /// The resolved title, so episode lookups skip re-resolving the show.
        var match: MediaMatch? = nil
        var imageFile: String? = nil
        var fetchedAt: Date

        func isFresh(now: Date = Date()) -> Bool {
            let ttl: TimeInterval = found
                ? 60 * 60 * 24 * 30   // a hit rarely changes
                : 60 * 60 * 24 * 3    // retry misses sooner; libraries get renamed
            return now.timeIntervalSince(fetchedAt) < ttl
        }
    }

    private let memory = NSCache<NSString, UIImage>()
    private let directory: URL
    private let maxBytes = 64 * 1024 * 1024

    /// Folder identity -> the artwork key of something seen inside it, so a
    /// folder can wear the poster of its contents once you have opened it.
    private var folderIndex: [String: String] = [:]
    private let folderIndexLimit = 3000
    private var folderIndexURL: URL { directory.appendingPathComponent("folders.json") }

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        // Versioned so a change in what we cache invalidates itself. v1 held
        // landscape episode stills, which are no longer wanted.
        directory = caches.appendingPathComponent("Artwork-v2", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        // Reclaim the superseded cache rather than leaving it to the LRU.
        let old = caches.appendingPathComponent("Artwork", isDirectory: true)
        if FileManager.default.fileExists(atPath: old.path) {
            try? FileManager.default.removeItem(at: old)
        }
        memory.countLimit = 200
        if let data = try? Data(contentsOf: folderIndexURL),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            folderIndex = decoded
        }
    }

    // MARK: - Folder posters

    /// Records that `key` is representative of `folder`.
    func rememberFolderPoster(folder: String, key: String) {
        guard !folder.isEmpty, !key.isEmpty, folderIndex[folder] != key else { return }
        if folderIndex.count >= folderIndexLimit { folderIndex.removeAll() }
        folderIndex[folder] = key
        if let data = try? JSONEncoder().encode(folderIndex) {
            try? data.write(to: folderIndexURL, options: .atomic)
        }
    }

    /// Poster for a folder, strictly from what is already cached — never a
    /// network call. A library can hold hundreds of folders, and looking each
    /// one up on sight would hammer the artwork APIs into rate limiting.
    func folderPoster(folder: String, folderName: String) -> UIImage? {
        // Raw keys are stored; the override-aware key is derived on read, so a
        // correction made inside the folder shows on the folder immediately.
        let nameKey = MediaNameParser.parse(folderName).queryKey
        if !nameKey.isEmpty, let image = image(for: ArtworkKey.show(nameKey)) { return image }
        // Otherwise fall back to whatever we saw inside it last time.
        if let key = folderIndex[folder], let image = image(for: ArtworkKey.show(key)) {
            return image
        }
        return nil
    }

    /// Filenames must be safe and stable for any title, so hash the key.
    private func digest(_ key: String) -> String {
        let data = Data(key.lowercased().utf8)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    func entry(for key: String) -> Entry? {
        let url = directory.appendingPathComponent(digest(key) + ".json")
        guard let data = try? Data(contentsOf: url),
              let entry = try? JSONDecoder().decode(Entry.self, from: data),
              entry.isFresh() else { return nil }
        return entry
    }

    func image(for key: String) -> UIImage? {
        if let cached = memory.object(forKey: digest(key) as NSString) { return cached }
        guard let entry = entry(for: key), entry.found,
              let file = entry.imageFile else { return nil }
        let url = directory.appendingPathComponent(file)
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: digest(key) as NSString)
        // Touch the file so pruning treats it as recently used.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return image
    }

    func store(key: String, title: String?, year: Int?,
               episodeTitle: String? = nil, match: MediaMatch? = nil,
               imageData: Data?) {
        let hash = digest(key)
        var imageFile: String?

        if let imageData, let image = UIImage(data: imageData) {
            let name = hash + ".jpg"
            try? imageData.write(to: directory.appendingPathComponent(name), options: .atomic)
            memory.setObject(image, forKey: hash as NSString)
            imageFile = name
        }

        let entry = Entry(found: imageFile != nil, title: title, year: year,
                          episodeTitle: episodeTitle, match: match,
                          imageFile: imageFile, fetchedAt: Date())
        if let data = try? JSONEncoder().encode(entry) {
            try? data.write(to: directory.appendingPathComponent(hash + ".json"), options: .atomic)
        }
    }

    /// Stores a resolved title without artwork, so sibling episodes can reuse it.
    func rememberMatch(_ match: MediaMatch, for key: String) {
        let hash = digest(key)
        var entry = entry(for: key) ?? Entry(found: false, fetchedAt: Date())
        entry.match = match
        entry.title = match.title
        entry.year = match.year
        entry.fetchedAt = Date()
        if let data = try? JSONEncoder().encode(entry) {
            try? data.write(to: directory.appendingPathComponent(hash + ".json"), options: .atomic)
        }
    }

    func storeMiss(key: String) {
        store(key: key, title: nil, year: nil, imageData: nil)
    }

    func clearAll() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil) else { return }
        files.forEach { try? FileManager.default.removeItem(at: $0) }
        memory.removeAllObjects()
        folderIndex.removeAll()
    }

    /// Drops the least recently used files once the cache exceeds its budget.
    func prune() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys) else { return }

        var total = 0
        var dated: [(url: URL, date: Date, size: Int)] = []
        for url in files {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let size = values?.fileSize ?? 0
            let date = values?.contentModificationDate ?? .distantPast
            total += size
            dated.append((url, date, size))
        }
        guard total > maxBytes else { return }

        for item in dated.sorted(by: { $0.date < $1.date }) where item.url != folderIndexURL {
            try? FileManager.default.removeItem(at: item.url)
            total -= item.size
            if total <= maxBytes / 2 { break }
        }
    }
}
