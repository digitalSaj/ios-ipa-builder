import SwiftUI

enum BrowseLayout: String, CaseIterable, Identifiable {
    case list, grid

    static let storageKey = "browseLayout"
    var id: String { rawValue }

    var label: String { self == .list ? "List" : "Thumbnails" }
    var symbol: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

/// Poster thumbnail for a file or folder, falling back to a tinted icon.
///
/// Sizing is left to the caller so the same loading logic serves the compact
/// list row and the large grid cell.
struct MediaThumb: View {
    let item: WebDAVItem
    /// Identity of the folder currently being browsed, used to remember which
    /// poster represents it.
    let folderID: String
    let enabled: Bool
    var cornerRadius: CGFloat = 8
    var watched: Bool = false
    /// Reports what the lookup learned, so rows can show the episode title.
    var onInfo: ((MediaInfo) -> Void)? = nil

    @State private var poster: UIImage?
    @AppStorage(MatchOverrides.versionKey) private var artworkVersion = 0

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    var body: some View {
        ZStack {
            if let poster {
                Image(uiImage: poster)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                placeholder
            }

            if watched {
                // Dim and tick, so a watched item reads at a glance.
                Color.black.opacity(0.45)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 18, weight: .bold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Theme.accent)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .task(id: "\(item.id)-\(artworkVersion)") { await load() }
    }

    private var placeholder: some View {
        let tint = Theme.tint(for: item.kind)
        return ZStack {
            tint.opacity(0.16)
            Image(systemName: item.kind.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(tint)
        }
    }

    private func load() async {
        guard enabled else { return }

        if item.isDirectory {
            // Cache-only: never a network call for folders.
            poster = nil
            let image = await ArtworkCache.shared.folderPoster(folder: folderKey,
                                                               folderName: item.name)
            guard !Task.isCancelled else { return }
            if let image { withAnimation(.easeIn(duration: 0.2)) { poster = image } }
            return
        }

        guard item.kind == .video else { return }
        let name = MediaNameParser.parse(item.name)
        let info = await ArtworkService.shared.info(for: name)
        guard !Task.isCancelled else { return }
        onInfo?(info)
        guard let image = info.image else { return }

        // Let the folder this file lives in borrow the poster next time.
        await ArtworkCache.shared.rememberFolderPoster(folder: folderID,
                                                       key: name.queryKey)
        withAnimation(.easeIn(duration: 0.2)) { poster = image }
    }

    /// For a folder row, the identity is the folder's own path, not the one
    /// being browsed — that is the key its contents recorded themselves under.
    private var folderKey: String {
        let scope = folderID.split(separator: "|").first.map(String.init) ?? ""
        return "\(scope)|\(item.href)"
    }
}
