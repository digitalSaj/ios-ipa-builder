import SwiftUI

struct BrowseView: View {
    let server: WebDAVServer
    /// Percent-encoded absolute path; nil means the server's base path.
    var path: String? = nil
    var title: String? = nil

    @EnvironmentObject private var store: ServerStore

    @State private var items: [WebDAVItem] = []
    @State private var phase: Phase = .loading
    @State private var search = ""
    @State private var playing: WebDAVItem?
    @State private var unsupported: WebDAVItem?

    enum Phase: Equatable {
        case loading, loaded, failed(String)
    }

    private var filtered: [WebDAVItem] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return items }
        return items.filter { $0.name.localizedCaseInsensitiveContains(q) }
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
        .task { if phase == .loading { await load() } }
        .refreshable { await load() }
        .fullScreenCover(item: $playing) { item in
            PlayerView(server: server,
                       password: store.password(for: server),
                       item: item)
        }
        .alert("Format not supported",
               isPresented: Binding(get: { unsupported != nil },
                                    set: { if !$0 { unsupported = nil } })) {
            Button("Try Anyway") {
                if let u = unsupported { unsupported = nil; playing = u }
            }
            Button("Cancel", role: .cancel) { unsupported = nil }
        } message: {
            Text("iOS has no decoder for \((unsupported?.name as NSString?)?.pathExtension.uppercased() ?? "this") files. Playback will most likely fail — MP4, M4V and MOV work natively.")
        }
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
            NavigationLink {
                BrowseView(server: server, path: item.href, title: item.name)
            } label: {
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
        switch item.playback {
        case .native:               playing = item
        case .unsupportedContainer: unsupported = item
        case .notMedia:             break
        }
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
                    }
                    if item.playback == .unsupportedContainer {
                        Text("·")
                        Text("no iOS decoder")
                            .foregroundStyle(.orange)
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
            } else if item.playback != .notMedia {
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
