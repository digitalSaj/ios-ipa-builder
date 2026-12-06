import Foundation

/// Subtitle text size, expressed the way libvlc does it: a divisor of the video
/// height. A bigger divisor means smaller text, and because it is relative, the
/// result looks the same on a 720p file and a 4K one.
enum SubtitleSize: String, CaseIterable, Identifiable {
    case tiny
    case small
    case normal
    case large

    static let storageKey = "subtitleSize"
    var id: String { rawValue }

    /// libvlc's own scale: 20 = Smaller, 18 = Small, 16 = Normal, 12 = Large.
    var divisor: Int {
        switch self {
        case .tiny:   return 26
        case .small:  return 20
        case .normal: return 16
        case .large:  return 12
        }
    }

    var label: String {
        switch self {
        case .tiny:   return "Tiny"
        case .small:  return "Small"
        case .normal: return "Normal"
        case .large:  return "Large"
        }
    }

    var detail: String {
        switch self {
        case .tiny:   return "Smallest"
        case .small:  return "Smaller than default"
        case .normal: return "VLC default"
        case .large:  return "Larger"
        }
    }

    /// Absolute pixel size for a given video height, for changing size mid-playback.
    func pixelSize(forVideoHeight height: CGFloat) -> Int {
        let base = height > 1 ? height : 1080
        return max(8, Int(base / CGFloat(divisor)))
    }
}
