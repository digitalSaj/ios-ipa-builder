import SwiftUI

struct ServerListView: View {
    @EnvironmentObject private var store: ServerStore
    @State private var editing: WebDAVServer?
    @State private var addingNew = false

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.background
                content
            }
            .navigationTitle("Servers")
            .toolbar {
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
            .sheet(isPresented: $addingNew) {
                ServerEditView(server: WebDAVServer())
            }
            .sheet(item: $editing) { server in
                ServerEditView(server: server)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if store.servers.isEmpty {
            emptyState
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(store.servers) { server in
                        NavigationLink {
                            BrowseView(server: server)
                        } label: {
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
                                store.delete(server)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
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
