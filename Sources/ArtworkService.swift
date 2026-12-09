import Foundation
import UIKit

/// Looks up poster art for a parsed filename.
///
/// **TVmaze** is the default source: genuinely free, no API key, no signup, and
/// good coverage of series including daily shows. It is TV only.
///
/// **TMDB** covers films as well and has better art, but requires a free key the
/// user pastes into Settings. Without one, films simply fall back to an icon —
/// preferable to shipping a key in a public repository, which would be both a
/// terms violation and trivially extractable from the binary.
actor ArtworkService {
    static let shared = ArtworkService()

    private var inFlight: [String: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        session = URLSession(configuration: config)
    }

    /// TMDB key, supplied by the user. Empty means TMDB is skipped.
    private var tmdbKey: String {
        UserDefaults.standard.string(forKey: "tmdbAPIKey")?
            .trimmingCharacters(in: .whitespaces) ?? ""
    }

    func poster(for name: MediaName) async -> UIImage? {
        let key = name.queryKey
        guard !key.isEmpty else { return nil }

        if let cached = await ArtworkCache.shared.image(for: key) { return cached }
        // A fresh negative entry means "we already looked, there is nothing".
        if let entry = await ArtworkCache.shared.entry(for: key), !entry.found { return nil }

        // Collapse duplicate requests: a folder of episodes resolves to one key.
        if let running = inFlight[key] { return await running.value }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            return await self.fetch(name: name, key: key)
        }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        return result
    }

    private func fetch(name: MediaName, key: String) async -> UIImage? {
        var imageURL: URL?
        var resolvedTitle: String?

        if name.isEpisodic {
            (imageURL, resolvedTitle) = await tvmaze(title: name.title)
            if imageURL == nil, !tmdbKey.isEmpty {
                (imageURL, resolvedTitle) = await tmdb(name: name, kind: "tv")
            }
        } else {
            if !tmdbKey.isEmpty {
                (imageURL, resolvedTitle) = await tmdb(name: name, kind: "movie")
            }
            if imageURL == nil {
                // Some "films" are really episodes of something TVmaze knows.
                (imageURL, resolvedTitle) = await tvmaze(title: name.title)
            }
        }

        guard let imageURL, let data = try? await download(imageURL) else {
            await ArtworkCache.shared.storeMiss(key: key)
            return nil
        }

        await ArtworkCache.shared.store(key: key, title: resolvedTitle,
                                        year: name.year, imageData: data)
        return UIImage(data: data)
    }

    private func download(_ url: URL) async throws -> Data? {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
        return data
    }

    // MARK: - Sources

    private func tvmaze(title: String) async -> (URL?, String?) {
        guard let q = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.tvmaze.com/singlesearch/shows?q=\(q)")
        else { return (nil, nil) }

        guard let data = try? await download(url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return (nil, nil) }

        let name = json["name"] as? String
        guard let image = json["image"] as? [String: Any] else { return (nil, name) }
        // "medium" is ~210x295 — plenty for a list thumbnail and far cheaper.
        let link = (image["medium"] as? String) ?? (image["original"] as? String)
        return (link.flatMap(URL.init(string:)), name)
    }

    private func tmdb(name: MediaName, kind: String) async -> (URL?, String?) {
        guard !tmdbKey.isEmpty,
              let q = name.title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else { return (nil, nil) }

        var string = "https://api.themoviedb.org/3/search/\(kind)?api_key=\(tmdbKey)&query=\(q)"
        if let year = name.year, kind == "movie" { string += "&year=\(year)" }
        guard let url = URL(string: string),
              let data = try? await download(url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = json["results"] as? [[String: Any]],
              let first = results.first
        else { return (nil, nil) }

        let title = (first["title"] as? String) ?? (first["name"] as? String)
        guard let path = first["poster_path"] as? String else { return (nil, title) }
        return (URL(string: "https://image.tmdb.org/t/p/w342\(path)"), title)
    }
}
