import Foundation

/// Title information recovered from a release-style filename.
struct MediaName: Equatable {
    var title: String
    var year: Int?
    var season: Int?
    var episode: Int?
    /// Daily shows are named by air date rather than season/episode.
    var airDate: String?

    var isEpisodic: Bool { season != nil || airDate != nil }

    /// Distinct key per episode, so each gets its own still and title.
    var episodeKey: String? {
        if let season, let episode { return "\(queryKey)|s\(season)e\(episode)" }
        if let airDate { return "\(queryKey)|d\(airDate)" }
        return nil
    }

    /// Cache and lookup key — stable across the junk that varies per release.
    var queryKey: String {
        var parts = [title.lowercased()]
        if let year, !isEpisodic { parts.append(String(year)) }
        return parts.joined(separator: " ")
    }
}

/// Parses scene/release filenames into something searchable.
///
/// These names are a soup of resolution, codec, source and group tags
/// ("Show.2026.11.03.Guest.720p.WEB.h264-EDITH[EZTV]"), so the strategy is to
/// find the first structural marker — SxxExx, an air date, or a year — treat
/// everything before it as the title, and discard the rest.
enum MediaNameParser {

    /// Tags that never belong to a title.
    private static let junk: Set<String> = [
        "720p", "1080p", "2160p", "480p", "576p", "4k", "uhd", "hd", "sd",
        "web", "webrip", "web-dl", "webdl", "bluray", "blu-ray", "brrip", "bdrip",
        "dvdrip", "dvd", "hdtv", "pdtv", "hdrip", "cam", "ts", "tc", "remux",
        "x264", "x265", "h264", "h265", "hevc", "avc", "xvid", "divx", "av1",
        "aac", "ac3", "eac3", "dts", "dd", "ddp", "truehd", "atmos", "flac", "mp3",
        "10bit", "8bit", "hdr", "hdr10", "dv", "dolby", "vision", "sdr",
        "proper", "repack", "internal", "limited", "extended", "uncut", "unrated",
        "multi", "dual", "subbed", "dubbed", "subs", "sub", "retail", "complete",
        "amzn", "nf", "hmax", "dsnp", "atvp", "hulu", "pcok", "stan", "itunes",
    ]

    private static func isJunk(_ token: String) -> Bool {
        let t = token.lowercased()
        if junk.contains(t) { return true }
        // Channel layouts and similar: 5.1, dd5, ddp5, h, 2 0
        if t.range(of: "^(dd|ddp|dts|aac|ac3|eac3)[0-9]$", options: .regularExpression) != nil { return true }
        if t.range(of: "^[0-9]$", options: .regularExpression) != nil { return true }
        return false
    }

    static func parse(_ filename: String) -> MediaName {
        // Drop the extension and any trailing [group] / release tag.
        var base = (filename as NSString).deletingPathExtension
        base = base.replacingOccurrences(of: "\\[[^\\]]*\\]", with: " ",
                                         options: .regularExpression)
        base = base.replacingOccurrences(of: "[._]+", with: " ",
                                         options: .regularExpression)
        base = base.replacingOccurrences(of: "\\s+", with: " ",
                                         options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        // SxxExx / SxxEyy-Ezz
        if let m = firstMatch(in: base, pattern: "(?i)\\bs(\\d{1,2})\\s?e(\\d{1,3})\\b") {
            let title = clean(String(base.prefix(upTo: m.range.lowerBound)))
            return MediaName(title: title,
                             year: year(in: title) ,
                             season: Int(m.groups[0]),
                             episode: Int(m.groups[1]))
        }

        // 1x02 style
        if let m = firstMatch(in: base, pattern: "(?i)\\b(\\d{1,2})x(\\d{1,3})\\b") {
            let title = clean(String(base.prefix(upTo: m.range.lowerBound)))
            return MediaName(title: title,
                             year: nil,
                             season: Int(m.groups[0]),
                             episode: Int(m.groups[1]))
        }

        // Daily shows: 2026 11 03
        if let m = firstMatch(in: base, pattern: "\\b(19|20)(\\d{2}) (\\d{2}) (\\d{2})\\b") {
            let title = clean(String(base.prefix(upTo: m.range.lowerBound)))
            let date = "\(m.groups[0])\(m.groups[1])-\(m.groups[2])-\(m.groups[3])"
            return MediaName(title: title, year: nil, season: nil, episode: nil, airDate: date)
        }

        // Movie: title followed by a year. Scan every year in the name, because
        // some titles *are* a year ("1917", "2012") — the first match would
        // leave an empty title, so take the first one with real text before it.
        for m in allMatches(in: base, pattern: "\\b((?:19|20)\\d{2})\\b") {
            let head = clean(String(base.prefix(upTo: m.range.lowerBound)))
            if !head.isEmpty {
                return MediaName(title: head, year: Int(m.groups[0]))
            }
        }

        return MediaName(title: clean(base), year: nil)
    }

    private static func year(in title: String) -> Int? {
        firstMatch(in: title, pattern: "\\b((?:19|20)\\d{2})\\b").flatMap { Int($0.groups[0]) }
    }

    /// Strips trailing junk tokens and leftover separators.
    private static func clean(_ s: String) -> String {
        var tokens = s.split(separator: " ").map(String.init)
        while let last = tokens.last, isJunk(last) || last == "-" {
            tokens.removeLast()
        }
        var out = tokens.joined(separator: " ")
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " -_·"))
        return out
    }

    private struct Match {
        let range: Range<String.Index>
        let groups: [String]
    }

    private static func allMatches(in s: String, pattern: String) -> [Match] {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return [] }
        return re.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { m in
            guard let r = Range(m.range, in: s) else { return nil }
            var groups: [String] = []
            for i in 1..<m.numberOfRanges {
                groups.append(Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "")
            }
            return Match(range: r, groups: groups)
        }
    }

    private static func firstMatch(in s: String, pattern: String) -> Match? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let r = Range(m.range, in: s) else { return nil }
        var groups: [String] = []
        for i in 1..<m.numberOfRanges {
            if let gr = Range(m.range(at: i), in: s) {
                groups.append(String(s[gr]))
            } else {
                groups.append("")
            }
        }
        return Match(range: r, groups: groups)
    }
}
