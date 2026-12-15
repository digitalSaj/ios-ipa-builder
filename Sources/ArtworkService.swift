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

    private var inFlight: [String: Task<MediaInfo, Never>] = [:]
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
        await info(for: name).image
    }

    /// Artwork plus whatever the source knows about this specific episode.
    ///
    /// Resolution is two-stage: find the show once, then ask for the episode.
    /// The show match is cached, so a folder of 24 episodes resolves the series
    /// a single time and then makes one cheap episode call each.
    func info(for name: MediaName) async -> MediaInfo {
        guard !name.queryKey.isEmpty else { return MediaInfo() }
        // Keys fold in any manual override, so a correction never reads the
        // entry cached for the previous match.
        let showKey = ArtworkKey.show(name.queryKey)
        let cacheKey = ArtworkKey.episode(name)

        if let entry = await ArtworkCache.shared.entry(for: cacheKey) {
            if entry.found {
                let image = await ArtworkCache.shared.image(for: cacheKey)
                return MediaInfo(image: image,
                                 episodeTitle: entry.episodeTitle,
                                 showTitle: entry.title)
            }
            // Fresh negative result: don't ask again yet.
            if cacheKey == showKey { return MediaInfo() }
        }

        if let running = inFlight[cacheKey] { return await running.value }
        let task = Task<MediaInfo, Never> { [weak self] in
            guard let self else { return MediaInfo() }
            return await self.resolve(name: name, showKey: showKey, cacheKey: cacheKey)
        }
        inFlight[cacheKey] = task
        let result = await task.value
        inFlight[cacheKey] = nil
        return result
    }

    private func resolve(name: MediaName, showKey: String, cacheKey: String) async -> MediaInfo {
        // 1. Which title is this?
        let match: MediaMatch?
        if let override = MatchOverrides.match(for: name.queryKey) {
            match = override
        } else if let cached = await ArtworkCache.shared.entry(for: showKey)?.match {
            match = cached
        } else {
            match = await resolveShow(name)
        }

        guard let match else {
            await ArtworkCache.shared.storeMiss(key: cacheKey)
            return MediaInfo()
        }

        // 2. Episode title, when this is an episode and the source can answer.
        //
        //    The episode *still* is deliberately not used. Stills are landscape
        //    while posters are portrait, so mixing them makes a grid ragged and
        //    forces a hard centre-crop in list rows. The series poster is used
        //    throughout and the episode name carries the per-episode detail.
        var episodeTitle: String?
        if name.isEpisodic, match.source == .tvmaze {
            episodeTitle = await tvmazeEpisode(showID: match.sourceID, name: name)?.title
        }
        let imageLink = match.posterURL

        guard let link = imageLink, let url = URL(string: link),
              let data = try? await download(url) else {
            await ArtworkCache.shared.store(key: cacheKey, title: match.title,
                                            year: match.year, episodeTitle: episodeTitle,
                                            match: match, imageData: nil)
            return MediaInfo(image: nil, episodeTitle: episodeTitle, showTitle: match.title)
        }

        await ArtworkCache.shared.store(key: cacheKey, title: match.title,
                                        year: match.year, episodeTitle: episodeTitle,
                                        match: match, imageData: data)

        // Cache the series poster under the show key as well. Sibling episodes
        // then skip the search, and — more visibly — the folder containing them
        // has a poster to wear, since an episode still is cached under the
        // episode key and would otherwise be invisible to the folder.
        if cacheKey != showKey {
            if await ArtworkCache.shared.image(for: showKey) == nil,
               let link = match.posterURL, let url = URL(string: link),
               let poster = try? await download(url) {
                await ArtworkCache.shared.store(key: showKey, title: match.title,
                                                year: match.year, match: match,
                                                imageData: poster)
            } else {
                await ArtworkCache.shared.rememberMatch(match, for: showKey)
            }
        }
        return MediaInfo(image: UIImage(data: data),
                         episodeTitle: episodeTitle,
                         showTitle: match.title)
    }

    /// First plausible title for a parsed filename.
    private func resolveShow(_ name: MediaName) async -> MediaMatch? {
        if name.isEpisodic {
            if let m = await tvmazeShow(title: name.title) { return m }
            if !tmdbKey.isEmpty { return await tmdbSearch(name.title, kind: "tv").first }
            return nil
        }
        if !tmdbKey.isEmpty, let m = await tmdbSearch(name.title, kind: "movie").first { return m }
        return await tvmazeShow(title: name.title)
    }

    private func tvmazeShow(title: String) async -> MediaMatch? {
        guard let q = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://api.tvmaze.com/singlesearch/shows?q=\(q)"),
              let data = try? await download(url),
              let show = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = show["id"] as? Int,
              let name = show["name"] as? String
        else { return nil }

        let image = show["image"] as? [String: Any]
        let premiered = show["premiered"] as? String
        return MediaMatch(source: .tvmaze,
                          sourceID: String(id),
                          imdbID: (show["externals"] as? [String: Any])?["imdb"] as? String,
                          title: name,
                          year: premiered.flatMap { Int($0.prefix(4)) },
                          posterURL: (image?["medium"] as? String) ?? (image?["original"] as? String))
    }

    private struct EpisodeResult {
        var title: String?
        var imageURL: String?
    }

    private func tvmazeEpisode(showID: String, name: MediaName) async -> EpisodeResult? {
        var link: String?
        if let season = name.season, let episode = name.episode {
            link = "https://api.tvmaze.com/shows/\(showID)/episodebynumber?season=\(season)&number=\(episode)"
        } else if let date = name.airDate {
            link = "https://api.tvmaze.com/shows/\(showID)/episodesbydate?date=\(date)"
        }
        guard let link, let url = URL(string: link),
              let data = try? await download(url) else { return nil }

        let object = try? JSONSerialization.jsonObject(with: data)
        // episodebynumber returns an object, episodesbydate an array.
        let episode: [String: Any]?
        if let dict = object as? [String: Any] {
            episode = dict
        } else {
            episode = (object as? [[String: Any]])?.first
        }
        guard let episode, let title = episode["name"] as? String else { return nil }

        let image = episode["image"] as? [String: Any]
        return EpisodeResult(title: title,
                             imageURL: (image?["medium"] as? String) ?? (image?["original"] as? String))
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

    private func download(_ url: URL) async throws -> Data? {
        // Metadata hosts are the rate-limited ones; images come from CDNs.
        let host = url.host ?? ""
        let isAPI = host.hasPrefix("api.")
        await (isAPI ? Limiters.api : Limiters.images).wait()

        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else { return nil }

        if http.statusCode == 429 {
            // Honour Retry-After when offered; otherwise back off generously.
            let retry = (http.value(forHTTPHeaderField: "Retry-After")
                            .flatMap(Double.init)) ?? 15
            await Limiters.api.backOff(retry)
            return nil
        }
        guard http.statusCode == 200 else { return nil }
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

/// What we know about a file after an artwork lookup.
struct MediaInfo {
    var image: UIImage?
    var episodeTitle: String?
    var showTitle: String?
}
