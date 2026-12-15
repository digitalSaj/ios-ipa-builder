import SwiftUI

struct ServerListView: View {
    @EnvironmentObject private var store: ServerStore
    @State private var editing: WebDAVServer?
    @State private var addingNew = false
    @State private var showSettings = false
    @State private var playing: (server: WebDAVServer, item: WebDAVItem)?
    @State private var routes: [BrowseRoute] = []
    @State private var didRestore = false

    var body: some View {
        NavigationStack(path: $routes) {
            ZStack {
                Theme.background
                content
            }
            .navigationDestination(for: BrowseRoute.self) { route in
                if let server = store.servers.first(where: { $0.id == route.serverID }) {
                    BrowseView(server: server, path: route.path, title: route.title)
                } else {
                    // The server was deleted while this screen sat in the stack.
                    Text("That server no longer exists.")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Servers")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        addingNew = true
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                    }
                    .accessibilityLabel("Add server")
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .sheet(isPresented: $addingNew) {
                ServerEditView(server: WebDAVServer())
            }
            .sheet(item: $editing) { server in
                ServerEditView(server: server)
            }
            .task { restoreLastLocation() }
            .onChange(of: routes) { newRoutes in
                // Walking back out to the server list means that is now where
                // you left off; don't dive back in next launch.
                if didRestore && newRoutes.isEmpty { LastLocation.clear() }
            }
        }
    }

    /// Reopens wherever you were last. Runs once per launch so it never fights
    /// with navigating back to the server list.
    private func restoreLastLocation() {
        guard !didRestore else { return }
        didRestore = true

        guard let last = LastLocation.load(),
              let server = store.servers.first(where: { $0.id == last.serverID })
        else { return }

        routes = BrowseRoute.chain(for: server, path: last.path)
    }

    @ViewBuilder
    private var content: some View {
        if store.servers.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(store.servers) { server in
                        NavigationLink(value: BrowseRoute.root(server)) {
                            ServerRow(server: server)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                editing = server
                            } label: {
                                Label("Edit", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                if LastLocation.load()?.serverID == server.id {
                                    LastLocation.clear()
                                }
                                store.delete(server)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                RecentlyPlayedView(servers: store.servers) { server, item in
                    playing = (server, item)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
            }
            .fullScreenCover(isPresented: Binding(
                get: { playing != nil },
                set: { if !$0 { playing = nil } }
            )) {
                if let playing {
                    PlayerRouter(server: playing.server,
                                 password: store.password(for: playing.server),
                                 item: playing.item)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(Theme.accentGradient)
            Text("No servers yet")
                .font(.title3.weight(.semibold))
            Text("Add a WebDAV server to browse and stream your video files.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                addingNew = true
            } label: {
                Text("Add Server")
                    .fontWeight(.semibold)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
                    .background(Theme.accentGradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .padding(.top, 4)
        }
        .padding(32)
    }
}

private struct ServerRow: View {
    let server: WebDAVServer

    var body: some View {
        HStack(spacing: 13) {
            IconBadge(symbol: "externaldrive.connected.to.line.below.fill",
                      tint: Theme.accent, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                Text(server.name.isEmpty ? server.host : server.name)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(server.displaySubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if server.scheme == .http {
                Text("HTTP")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Color.orange.opacity(0.18), in: Capsule())
                    .foregroundStyle(.orange)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .card()
    }
}
