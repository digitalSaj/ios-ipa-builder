import SwiftUI

struct BrowseView: View {
    let server: WebDAVServer
    /// Percent-encoded absolute path; nil means the server's base path.
    var path: String? = nil
    var title: String? = nil

    @EnvironmentObject private var store: ServerStore
    @AppStorage(SortOrder.storageKey) private var sortOrder: SortOrder = .nameAZ

    @State private var items: [WebDAVItem] = []
    @State private var phase: Phase = .loading
    @State private var search = ""
    @State private var playing: WebDAVItem?

    enum Phase: Equatable {
        case loading, loaded, failed(String)
    }

    private var filtered: [WebDAVItem] {
        let q = search.trimmingCharacters(in: .whitespaces)
        let matched = q.isEmpty
            ? items
            : items.filter { $0.name.localizedCaseInsensitiveContains(q) }
        return sortOrder.sort(matched)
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
        .fullScreenCover(item: $playing) { item in
            PlayerRouter(server: server,
                         password: store.password(for: server),
                         item: item)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Label(order.label, systemImage: order.symbol).tag(order)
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
                } else {
                    ForEach(filtered) { item in
                        row(for: item)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .searchable(text: $search, prompt: "Filter this folder")
    }

    @ViewBuilder
    private func row(for item: WebDAVItem) -> some View {
        if item.isDirectory {
            NavigationLink(value: BrowseRoute(serverID: server.id,
                                              path: item.href,
                                              title: item.name)) {
                ItemRow(item: item)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                open(item)
            } label: {
                ItemRow(item: item)
            }
            .buttonStyle(.plain)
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

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: item.kind.symbol, tint: Theme.tint(for: item.kind))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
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
                    if item.engine == .vlc {
                        Text("·")
                        Text("VLC")
                            .foregroundStyle(Theme.accentAlt)
                            .fontWeight(.semibold)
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
