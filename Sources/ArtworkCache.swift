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
        var title: String?
        var year: Int?
        var imageFile: String?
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

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        directory = caches.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        memory.countLimit = 200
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

    func store(key: String, title: String?, year: Int?, imageData: Data?) {
        let hash = digest(key)
        var imageFile: String?

        if let imageData, let image = UIImage(data: imageData) {
            let name = hash + ".jpg"
            try? imageData.write(to: directory.appendingPathComponent(name), options: .atomic)
            memory.setObject(image, forKey: hash as NSString)
            imageFile = name
        }

        let entry = Entry(found: imageFile != nil, title: title, year: year,
                          imageFile: imageFile, fetchedAt: Date())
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

        for item in dated.sorted(by: { $0.date < $1.date }) {
            try? FileManager.default.removeItem(at: item.url)
            total -= item.size
            if total <= maxBytes / 2 { break }
        }
    }
}
