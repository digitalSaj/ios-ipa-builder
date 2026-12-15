import Foundation

/// A specific title a file has been matched to.
struct MediaMatch: Codable, Hashable, Identifiable {
    enum Source: String, Codable {
        case tvmaze, tmdbTV, tmdbMovie

        var label: String {
            switch self {
            case .tvmaze:     return "TV"
            case .tmdbTV:     return "TV"
            case .tmdbMovie:  return "Film"
            }
        }
    }

    var source: Source
    var sourceID: String
    /// IMDb id (tt…), kept as the stable cross-service identifier.
    var imdbID: String?
    var title: String
    var year: Int?
    var posterURL: String?

    var id: String { "\(source.rawValue):\(sourceID)" }

    var subtitle: String {
        var parts = [source.label]
        if let year { parts.append(String(year)) }
        if let imdbID { parts.append(imdbID) }
        return parts.joined(separator: " · ")
    }
}

/// Manual corrections: artwork key → the title the user picked.
///
/// Stored in UserDefaults rather than the artwork cache because this is a user
/// decision, not regenerable data — it must survive a cache purge.
enum MatchOverrides {
    private static let key = "matchOverrides.v1"
    /// Bumped on every change; views key their artwork tasks on it so a
    /// correction refreshes immediately.
    static let versionKey = "artworkVersion"

    private static func load() -> [String: MediaMatch] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let map = try? JSONDecoder().decode([String: MediaMatch].self, from: data)
        else { return [:] }
        return map
    }

    private static func save(_ map: [String: MediaMatch]) {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: key)
        }
        let v = UserDefaults.standard.integer(forKey: versionKey)
        UserDefaults.standard.set(v &+ 1, forKey: versionKey)
    }

    static func match(for queryKey: String) -> MediaMatch? {
        load()[queryKey]
    }

    static func set(_ match: MediaMatch?, for queryKey: String) {
        var map = load()
        if let match {
            map[queryKey] = match
        } else {
            map.removeValue(forKey: queryKey)
        }
        save(map)
    }

    static func clearAll() {
        UserDefaults.standard.removeObject(forKey: key)
        let v = UserDefaults.standard.integer(forKey: versionKey)
        UserDefaults.standard.set(v &+ 1, forKey: versionKey)
    }
}

/// Builds artwork cache keys.
///
/// A manual correction is folded into the key itself. Without that, choosing a
/// new title would still be served the old entry until its TTL expired — the
/// override would appear to do nothing.
enum ArtworkKey {
    /// Show-level key for a parsed title.
    static func show(_ queryKey: String) -> String {
        guard let match = MatchOverrides.match(for: queryKey) else { return queryKey }
        return "\(queryKey)#\(match.id)"
    }

    /// Episode-level key, built on top of the show key.
    static func episode(_ name: MediaName) -> String {
        let base = show(name.queryKey)
        if let season = name.season, let episode = name.episode {
            return "\(base)|s\(season)e\(episode)"
        }
        if let date = name.airDate { return "\(base)|d\(date)" }
        return base
    }
}
