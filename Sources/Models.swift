import Foundation

enum URLScheme: String, Codable, CaseIterable, Identifiable {
    case https, http
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
}

/// A saved WebDAV endpoint. The password is never stored here — it lives in the
/// Keychain, keyed by `id`.
struct WebDAVServer: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var scheme: URLScheme = .https
    var host: String = ""
    var port: Int? = nil
    var basePath: String = "/"
    var username: String = ""
    /// Home servers very often use a self-signed certificate. Opt-in, per server.
    var allowUntrustedCertificate: Bool = false

    /// Leading slash, no trailing slash (except for root, which stays "/").
    var normalizedBasePath: String {
        var p = basePath.trimmingCharacters(in: .whitespaces)
        if p.isEmpty { return "/" }
        if !p.hasPrefix("/") { p = "/" + p }
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }

    var baseURL: URL? {
        var c = URLComponents()
        c.scheme = scheme.rawValue
        c.host = host.trimmingCharacters(in: .whitespaces)
        c.port = port
        c.path = normalizedBasePath
        return c.url
    }

    var displaySubtitle: String {
        var s = "\(scheme.rawValue)://\(host)"
        if let port { s += ":\(port)" }
        let bp = normalizedBasePath
        if bp != "/" { s += bp }
        return s
    }

    var isValid: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && baseURL != nil
    }
}

/// Which engine should play a given file.
enum PlaybackEngine {
    /// AVFoundation decodes it natively: hardware decode, best battery, AirPlay, PiP.
    case native
    /// Needs libvlc's software decoders (Matroska, AVI, WebM, …).
    case vlc
    /// Not a media file.
    case none
}

enum FileKind {
    case folder, video, audio, image, document, archive, other

    var symbol: String {
        switch self {
        case .folder:   return "folder.fill"
        case .video:    return "film.fill"
        case .audio:    return "music.note"
        case .image:    return "photo.fill"
        case .document: return "doc.text.fill"
        case .archive:  return "shippingbox.fill"
        case .other:    return "doc.fill"
        }
    }
}

struct WebDAVItem: Identifiable, Hashable {
    /// Percent-encoded absolute path on the server; unique per listing.
    var href: String
    var name: String
    var isDirectory: Bool
    var size: Int64?
    var contentType: String?
    var modified: Date?

    var id: String { href }

    private var ext: String {
        (name as NSString).pathExtension.lowercased()
    }

    var kind: FileKind {
        if isDirectory { return .folder }
        switch ext {
        case "mp4", "m4v", "mov", "mkv", "avi", "webm", "wmv", "flv", "mpg",
             "mpeg", "ts", "m2ts", "3gp", "ogv", "vob", "m3u8", "divx", "rmvb":
            return .video
        case "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "alac", "wma":
            return .audio
        case "jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "bmp", "tiff":
            return .image
        case "pdf", "txt", "md", "rtf", "doc", "docx", "pages", "epub":
            return .document
        case "zip", "rar", "7z", "tar", "gz", "bz2", "xz", "iso":
            return .archive
        default:
            return .other
        }
    }

    /// AVFoundation ships no Matroska/AVI/WebM decoders, so those go to libvlc.
    /// Everything AVFoundation *can* decode stays on AVFoundation deliberately —
    /// hardware decoding is dramatically easier on the battery.
    var engine: PlaybackEngine {
        switch kind {
        case .video, .audio: break
        default: return .none
        }
        switch ext {
        case "mp4", "m4v", "mov", "3gp", "m3u8",
             "mp3", "m4a", "aac", "wav", "alac":
            return .native
        default:
            return .vlc
        }
    }

    var sizeText: String? {
        guard let size, !isDirectory else { return nil }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var modifiedText: String? {
        guard let modified else { return nil }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f.localizedString(for: modified, relativeTo: Date())
    }
}
