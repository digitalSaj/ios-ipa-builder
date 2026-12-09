import Foundation

/// Subtitle text size, as a percentage of whatever VLC would render by default.
///
/// Earlier versions mixed two mechanisms — `freetype-rel-fontsize` (a divisor of
/// the video height) set at load, and `setTextRendererFontSize:` (absolute
/// pixels) at runtime. Absolute overrides relative in libvlc, so the two fought
/// and the result tracked neither setting. One mechanism now, and `normal`
/// deliberately sets nothing at all, so it is exactly VLC's own default.
enum SubtitleSize: String, CaseIterable, Identifiable {
    case tiny
    case small
    case normal
    case large

    static let storageKey = "subtitleSizeV2"
    var id: String { rawValue }

    /// Percentage for libvlc's `sub-text-scale` (valid range 10–500).
    var scalePercent: Int {
        switch self {
        case .tiny:   return 50
        case .small:  return 70
        case .normal: return 100
        case .large:  return 130
        }
    }

    /// Nil at 100%: leaving the option off guarantees stock VLC sizing.
    var mediaOption: String? {
        scalePercent == 100 ? nil : ":sub-text-scale=\(scalePercent)"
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
        case .tiny:   return "50% of normal"
        case .small:  return "70% of normal"
        case .normal: return "VLC default"
        case .large:  return "130% of normal"
        }
    }
}
