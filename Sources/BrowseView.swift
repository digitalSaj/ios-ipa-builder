import SwiftUI

struct BrowseView: View {
    let server: WebDAVServer
    /// Percent-encoded absolute path; nil means the server's base path.
    var path: String? = nil
    var title: String? = nil

    @EnvironmentObject private var store: ServerStore
    @AppStorage(SortOrder.storageKey) private var sortOrder: SortOrder = .nameAZ
    @AppStorage("showAllFiles") private var showAllFiles = false
    @AppStorage("showArtwork") private var showArtwork = true
    @AppStorage(BrowseLayout.storageKey) private var layout: BrowseLayout = .list
    @AppStorage("hideWatched") private var hideWatched = false
    @ObservedObject private var playback = PlaybackStore.shared

    @State private var items: [WebDAVItem] = []
    @State private var phase: Phase = .loading
    @State private var search = ""
    @State private var playing: WebDAVItem?
    @State private var fixingMatch: WebDAVItem?

    enum Phase: Equatable {
        case loading, loaded, failed(String)
    }

    private var filtered: [WebDAVItem] {
        var working = items
        if !showAllFiles {
            // Folders always stay: hiding them would break navigation.
            working = working.filter { $0.isDirectory || $0.engine != .none }
        }
        if hideWatched {
            working = working.filter { $0.isDirectory || !isWatched($0) }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            working = working.filter { $0.name.localizedCaseInsensitiveContains(q) }
        }
        return sortOrder.sort(working)
    }

    private func fileKey(_ item: WebDAVItem) -> String {
        PlaybackStore.fileKey(serverID: server.id, href: item.href)
    }

    private func isWatched(_ item: WebDAVItem) -> Bool {
        playback.isWatched(key: fileKey(item))
    }

    /// Everything playable in this folder, in display order — the auto-play queue.
    private var queue: [WebDAVItem] {
        filtered.filter { !$0.isDirectory && $0.engine != .none }
    }

    /// Stable identity for this folder across servers.
    private var folderID: String { "\(server.id.uuidString)|\(path ?? server.normalizedBasePath)" }

    /// How many entries the media filter is holding back, for the footer note.
    private var hiddenCount: Int {
        showAllFiles ? 0 : items.filter { !$0.isDirectory && $0.engine == .none }.count
    }

    var body: some View {
        ZStack {
            Theme.background
            switch phase {
            case .loading:
                ProgressView("Loading…")
            case .failed(let message):
                ErrorState(message: message) { Task { await load() } }
            case .loaded:
                list
            }
        }
        .navigationTitle(title ?? server.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                sortMenu
            }
        }
        .task {
            // Remember this folder so the app reopens here.
            LastLocation.save(serverID: server.id, path: path)
            if phase == .loading { await load() }
        }
        .refreshable { await load() }
        .sheet(item: $fixingMatch) { item in
            MediaPickerView(fileName: item.name)
        }
        .fullScreenCover(item: $playing) { item in
            PlayerRouter(server: server,
                         password: store.password(for: server),
                         item: item,
                         queue: queue)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Label(order.label, systemImage: order.symbol).tag(order)
                }
            }
            Section {
                Picker("Layout", selection: $layout) {
                    ForEach(BrowseLayout.allCases) { l in
                        Label(l.label, systemImage: l.symbol).tag(l)
                    }
                }
            }
            Section {
                Toggle(isOn: $showAllFiles) {
                    Label("Show non-media files", systemImage: "doc")
                }
                Toggle(isOn: $hideWatched) {
                    Label("Hide watched", systemImage: "checkmark.circle")
                }
                Toggle(isOn: $showArtwork) {
                    Label("Show poster art", systemImage: "photo")
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityLabel("Sort: \(sortOrder.label)")
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if filtered.isEmpty {
                    Text(items.isEmpty ? "This folder is empty." : "No matches.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.top, 48)
                } else if layout == .grid {
                    LazyVGrid(columns: gridColumns, spacing: 16) {
                        ForEach(filtered) { item in
                            cell(for: item)
                        }
                    }
                    if hiddenCount > 0 {
                        Text("\(hiddenCount) non-media file\(hiddenCount == 1 ? "" : "s") hidden")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 6)
                    }
                } else {
                    ForEach(filtered) { item in
                        row(for: item)
                    }
                    if hiddenCount > 0 {
                        Text("\(hiddenCount) non-media file\(hiddenCount == 1 ? "" : "s") hidden")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .searchable(text: $search, prompt: "Filter this folder")
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 104, maximum: 160), spacing: 14, alignment: .top)]
    }

    @ViewBuilder
    private func cell(for item: WebDAVItem) -> some View {
        if item.isDirectory {
            NavigationLink(value: BrowseRoute(serverID: server.id,
                                              path: item.href,
                                              title: item.name)) {
                PosterCell(item: item, folderID: folderID, artwork: showArtwork)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                open(item)
            } label: {
                PosterCell(item: item, folderID: folderID, artwork: showArtwork,
                           watched: isWatched(item))
            }
            .buttonStyle(.plain)
            .contextMenu { matchMenu(for: item) }
        }
    }

    @ViewBuilder
    private func row(for item: WebDAVItem) -> some View {
        if item.isDirectory {
            NavigationLink(value: BrowseRoute(serverID: server.id,
                                              path: item.href,
                                              title: item.name)) {
                ItemRow(item: item, highlightDate: sortOrder.isByDate,
                        artwork: showArtwork, folderID: folderID)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                open(item)
            } label: {
                ItemRow(item: item, highlightDate: sortOrder.isByDate,
                        artwork: showArtwork, folderID: folderID,
                        watched: isWatched(item))
            }
            .buttonStyle(.plain)
            .contextMenu { matchMenu(for: item) }
        }
    }

    @ViewBuilder
    private func matchMenu(for item: WebDAVItem) -> some View {
        if item.engine != .none {
            let watched = isWatched(item)
            Button {
                playback.setWatched(!watched,
                                    context: PlaybackContext(server: server, item: item))
            } label: {
                Label(watched ? "Mark as unwatched" : "Mark as watched",
                      systemImage: watched ? "circle" : "checkmark.circle")
            }
            Button {
                fixingMatch = item
            } label: {
                Label("Choose media…", systemImage: "magnifyingglass")
            }
            let key = PlaybackStore.fileKey(serverID: server.id, href: item.href)
            if let record = PlaybackStore.shared.record(forKey: key), record.seconds > 0 {
                Button(role: .destructive) {
                    PlaybackStore.shared.remove(key)
                } label: {
                    Label("Forget playback position", systemImage: "gobackward")
                }
            }
        }
    }

    private func open(_ item: WebDAVItem) {
        guard item.engine != .none else { return }
        playing = item
    }

    private func load() async {
        let client = WebDAVClient(server: server, password: store.password(for: server))
        do {
            let result = try await client.list(path: path)
            items = result
            phase = .loaded
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}

private struct ItemRow: View {
    let item: WebDAVItem
    var highlightDate = false
    var artwork = true
    var folderID = ""
    var watched = false

    @State private var episodeTitle: String?

    var body: some View {
        HStack(spacing: 12) {
            MediaThumb(item: item, folderID: folderID, enabled: artwork,
                       cornerRadius: 6, watched: watched,
                       onInfo: { episodeTitle = $0.episodeTitle })
                .frame(width: 38, height: 54)

            VStack(alignment: .leading, spacing: 2) {
                Text(episodeTitle ?? item.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    if let s = item.sizeText {
                        Text(s)
                    }
                    if item.sizeText != nil && item.modifiedText != nil {
                        Text("·")
                    }
                    if let m = item.modifiedText {
                        Text(m)
                            .foregroundStyle(highlightDate ? Theme.accent : .secondary)
                            .fontWeight(highlightDate ? .semibold : .regular)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            if item.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            } else if item.engine != .none {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.tint(for: item.kind))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

/// Grid cell: poster above, name below.
private struct PosterCell: View {
    let item: WebDAVItem
    let folderID: String
    var artwork = true
    var watched = false

    @State private var episodeTitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                MediaThumb(item: item, folderID: folderID, enabled: artwork,
                           cornerRadius: 10, watched: watched,
                           onInfo: { episodeTitle = $0.episodeTitle })
                    .frame(maxWidth: .infinity)
                    // Poster proportions; folders get the same shape so rows
                    // stay aligned regardless of what each entry is.
                    .aspectRatio(2.0 / 3.0, contentMode: .fit)

                badge
                    .padding(6)
            }

            Text(episodeTitle ?? item.name)
                .font(.caption2)
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var badge: some View {
        if item.isDirectory {
            Image(systemName: "folder.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(5)
                .background(.black.opacity(0.45), in: Circle())
        } else if item.engine != .none {
            Image(systemName: "play.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .padding(5)
                .background(.black.opacity(0.45), in: Circle())
        }
    }
}

private struct ErrorState: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 42))
                .foregroundStyle(.orange)
            Text("Couldn't load")
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Try Again", action: retry)
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
        }
        .padding(30)
    }
}
