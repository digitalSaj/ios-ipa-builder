import Foundation

@MainActor
final class ServerStore: ObservableObject {
    @Published private(set) var servers: [WebDAVServer] = []

    private let key = "savedServers.v1"

    init() { load() }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([WebDAVServer].self, from: data)
        else { return }
        servers = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(servers) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    func save(_ server: WebDAVServer, password: String) {
        var s = server
        if s.name.trimmingCharacters(in: .whitespaces).isEmpty { s.name = s.host }
        if let i = servers.firstIndex(where: { $0.id == s.id }) {
            servers[i] = s
        } else {
            servers.append(s)
        }
        Keychain.set(password, for: s.id)
        persist()
    }

    func delete(_ server: WebDAVServer) {
        servers.removeAll { $0.id == server.id }
        Keychain.delete(server.id)
        persist()
    }

    func delete(at offsets: IndexSet) {
        offsets.map { servers[$0] }.forEach { Keychain.delete($0.id) }
        servers.remove(atOffsets: offsets)
        persist()
    }

    func password(for server: WebDAVServer) -> String {
        Keychain.get(server.id)
    }
}
