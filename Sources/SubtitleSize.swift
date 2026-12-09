import Foundation

/// Subtitle text size.
///
/// On iOS, MobileVLCKit renders subtitles with the **quartztext** module, and
/// `setTextRendererFontSize:` writes a *relative* value there — a divisor of the
/// video height, so a bigger number means smaller text. VLC-iOS surfaces the
/// same scale as "Relative font-size".
///
/// This is why earlier attempts failed: `freetype-*` options are ignored
/// entirely (wrong renderer), `sub-text-scale` is not honoured by VLC 3, and
/// feeding an absolute pixel value into a divisor produced microscopic text.
enum SubtitleSize: String, CaseIterable, Identifiable {
    case tiny
    case small
    case medium
    case normal
    case large

    static let storageKey = "subtitleSizeV3"
    var id: String { rawValue }

    /// Divisor of video height. Smaller value = larger text. VLC's own default
    /// is 16, which renders very large on a phone.
    var divisor: Int {
        switch self {
        case .tiny:   return 36
        case .small:  return 28
        case .medium: return 22
        case .normal: return 16
        case .large:  return 12
        }
    }

    var label: String {
        switch self {
        case .tiny:   return "Tiny"
        case .small:  return "Small"
        case .medium: return "Medium"
        case .normal: return "Normal"
        case .large:  return "Large"
        }
    }

    var detail: String {
        switch self {
        case .tiny:   return "Smallest"
        case .small:  return "Noticeably smaller"
        case .medium: return "Moderately smaller"
        case .normal: return "VLC default — large on a phone"
        case .large:  return "Larger than default"
        }
    }
}
