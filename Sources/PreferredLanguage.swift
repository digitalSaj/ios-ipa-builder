import Foundation

/// Preferred language for audio or subtitle tracks, matched against the track
/// names libvlc reports.
enum PreferredLanguage: String, CaseIterable, Identifiable {
    case auto
    case off
    case english, hindi, bengali, tamil, telugu
    case spanish, french, german, italian, portuguese
    case russian, arabic, japanese, korean, chinese

    static let audioKey = "preferredAudioLanguage"
    static let subtitleKey = "preferredSubtitleLanguage"

    var id: String { rawValue }

    /// Options valid for an audio track — "off" would mean a silent video.
    static var audioCases: [PreferredLanguage] { allCases.filter { $0 != .off } }

    var label: String {
        switch self {
        case .auto:       return "Auto (leave to the file)"
        case .off:        return "Off"
        case .english:    return "English"
        case .hindi:      return "Hindi"
        case .bengali:    return "Bengali"
        case .tamil:      return "Tamil"
        case .telugu:     return "Telugu"
        case .spanish:    return "Spanish"
        case .french:     return "French"
        case .german:     return "German"
        case .italian:    return "Italian"
        case .portuguese: return "Portuguese"
        case .russian:    return "Russian"
        case .arabic:     return "Arabic"
        case .japanese:   return "Japanese"
        case .korean:     return "Korean"
        case .chinese:    return "Chinese"
        }
    }

    /// ISO 639-1 and 639-2 codes plus the English name, which is what most
    /// muxers actually write into the track title.
    var codes: [String] {
        switch self {
        case .auto, .off: return []
        case .english:    return ["en", "eng", "english"]
        case .hindi:      return ["hi", "hin", "hindi"]
        case .bengali:    return ["bn", "ben", "bengali", "bangla"]
        case .tamil:      return ["ta", "tam", "tamil"]
        case .telugu:     return ["te", "tel", "telugu"]
        case .spanish:    return ["es", "spa", "esp", "spanish", "castellano"]
        case .french:     return ["fr", "fra", "fre", "french", "francais"]
        case .german:     return ["de", "deu", "ger", "german", "deutsch"]
        case .italian:    return ["it", "ita", "italian", "italiano"]
        case .portuguese: return ["pt", "por", "portuguese", "portugues"]
        case .russian:    return ["ru", "rus", "russian"]
        case .arabic:     return ["ar", "ara", "arabic"]
        case .japanese:   return ["ja", "jpn", "japanese"]
        case .korean:     return ["ko", "kor", "korean"]
        case .chinese:    return ["zh", "zho", "chi", "chinese", "mandarin", "cantonese"]
        }
    }

    /// Value for libvlc's `audio-language` / `sub-language` options.
    var optionValue: String? {
        codes.isEmpty ? nil : codes.joined(separator: ",")
    }

    /// Matches whole tokens, never substrings: "en" appears inside "French", so
    /// a naive `contains` would pick the French track for an English preference.
    func matches(_ trackName: String) -> Bool {
        guard !codes.isEmpty else { return false }
        let tokens = trackName
            .lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return codes.contains { tokens.contains($0) }
    }

    func firstMatch(in tracks: [MediaTrack]) -> MediaTrack? {
        tracks.first { $0.id >= 0 && matches($0.name) }
    }
}
