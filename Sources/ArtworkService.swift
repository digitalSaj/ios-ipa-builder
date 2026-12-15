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

        // A manual correction wins over anything we would search for.
        if let override = MatchOverrides.match(for: key) {
            return await poster(forOverride: override, key: key)
        }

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

    /// Fetches (and caches) the poster for a user-chosen match.
    private func poster(forOverride match: MediaMatch, key: String) async -> UIImage? {
        let cacheKey = key + "#" + match.id
        if let cached = await ArtworkCache.shared.image(for: cacheKey) { return cached }
        guard let link = match.posterURL, let url = URL(string: link),
              let data = try? await download(url) else { return nil }
        await ArtworkCache.shared.store(key: cacheKey, title: match.title,
                                        year: match.year, imageData: data)
        return UIImage(data: data)
    }

    /// Candidate titles for the manual picker.
    func search(_ query: String) async -> [MediaMatch] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > 1 else { return [] }

        var results = await tvmazeSearch(trimmed)
        if !tmdbKey.isEmpty {
            results += await tmdbSearch(trimmed, kind: "movie")
            results += await tmdbSearch(trimmed, kind: "tv")
        }
        return results
    }

    private func tvmazeSearch(_ query: String) async -> [MediaMatch] {
        guard let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.tvmaze.com/search/shows?q=\(q)"),
              let data = try? await download(url),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }

        return rows.compactMap { row in
            guard let show = row["show"] as? [String: Any],
                  let id = show["id"] as? Int,
                  let name = show["name"] as? String else { return nil }
            let image = show["image"] as? [String: Any]
            let link = (image?["medium"] as? String) ?? (image?["original"] as? String)
            let year = (show["premiered"] as? String)?.prefix(4)
            return MediaMatch(source: .tvmaze,
                              sourceID: String(id),
                              imdbID: (show["externals"] as? [String: Any])?["imdb"] as? String,
                              title: name,
                              year: year.flatMap { Int($0) },
                              posterURL: link)
        }
    }

    private func tmdbSearch(_ query: String, kind: String) async -> [MediaMatch] {
        guard !tmdbKey.isEmpty,
              let q = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.themoviedb.org/3/search/\(kind)?api_key=\(tmdbKey)&query=\(q)"),
              let data = try? await download(url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["results"] as? [[String: Any]]
        else { return [] }

        return rows.prefix(10).compactMap { row in
            guard let id = row["id"] as? Int else { return nil }
            let title = (row["title"] as? String) ?? (row["name"] as? String) ?? "Untitled"
            let date = (row["release_date"] as? String) ?? (row["first_air_date"] as? String) ?? ""
            let path = row["poster_path"] as? String
            return MediaMatch(source: kind == "movie" ? .tmdbMovie : .tmdbTV,
                              sourceID: String(id),
                              imdbID: nil,
                              title: title,
                              year: Int(date.prefix(4)),
                              posterURL: path.map { "https://image.tmdb.org/t/p/w342\($0)" })
        }
    }

    /// Downloads a poster for an arbitrary match, used by the picker's previews.
    func previewImage(_ match: MediaMatch) async -> UIImage? {
        guard let link = match.posterURL, let url = URL(string: link),
              let data = try? await download(url) else { return nil }
        return UIImage(data: data)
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
