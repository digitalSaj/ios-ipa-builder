import SwiftUI

/// Continue-watching shelf under the server list.
struct RecentlyPlayedView: View {
    let servers: [WebDAVServer]
    let onPlay: (WebDAVServer, WebDAVItem) -> Void

    @ObservedObject private var store = PlaybackStore.shared
    @AppStorage("showArtwork") private var showArtwork = true

    private var records: [PlaybackRecord] { store.recent(limit: 9, servers: servers) }

    private let columns = [GridItem(.adaptive(minimum: 96, maximum: 150), spacing: 12, alignment: .top)]

    var body: some View {
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Recently Played")
                        .font(.headline)
                    Spacer()
                    Menu {
                        Button(role: .destructive) {
                            store.clearAll()
                        } label: {
                            Label("Clear history", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 4)

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(records) { record in
                        if let server = servers.first(where: { $0.id == record.serverID }) {
                            Button {
                                onPlay(server, record.item)
                            } label: {
                                RecentCell(record: record, artwork: showArtwork)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button(role: .destructive) {
                                    store.remove(record.fileKey)
                                } label: {
                                    Label("Remove", systemImage: "xmark")
                                }
                            }
                        }
                    }
                }
            }
            .padding(.top, 10)
        }
    }
}

private struct RecentCell: View {
    let record: PlaybackRecord
    var artwork = true

    @State private var poster: UIImage?
    @AppStorage(MatchOverrides.versionKey) private var artworkVersion = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                ZStack {
                    if let poster {
                        Image(uiImage: poster).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Theme.accent.opacity(0.14)
                        Image(systemName: "film.fill")
                            .font(.title3)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)

                // How far in you are, drawn across the bottom of the poster.
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(.black.opacity(0.45))
                        Rectangle()
                            .fill(Theme.accent)
                            .frame(width: max(2, geo.size.width * record.fraction))
                    }
                }
                .frame(height: 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
            )

            Text(record.title ?? record.name)
                .font(.caption2)
                .lineLimit(2)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(record.fileKey)-\(artworkVersion)") {
            guard artwork else { return }
            // Cache first; only hits the network if this was never resolved.
            poster = await ArtworkService.shared.poster(
                for: MediaNameParser.parse(record.name))
        }
    }
}
