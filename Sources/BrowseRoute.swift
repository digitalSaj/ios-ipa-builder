import Foundation

/// One level in the browsing stack. Value-typed so NavigationStack can restore
/// a whole chain at launch.
struct BrowseRoute: Hashable, Codable {
    let serverID: UUID
    /// Percent-encoded absolute path; nil means the server's base path.
    let path: String?
    let title: String

    static func root(_ server: WebDAVServer) -> BrowseRoute {
        BrowseRoute(serverID: server.id,
                    path: nil,
                    title: server.name.isEmpty ? server.host : server.name)
    }

    /// Rebuilds the full ancestor chain for a path, so a restored session still
    /// has working Back navigation instead of a single orphaned screen.
    static func chain(for server: WebDAVServer, path: String?) -> [BrowseRoute] {
        let rootRoute = root(server)
        guard let path, !path.isEmpty else { return [rootRoute] }

        let base = server.normalizedBasePath
        guard path.hasPrefix(base) else {
            // Path doesn't sit under the base path; don't guess at ancestors.
            let name = path.split(separator: "/").last.map(String.init) ?? path
            return [rootRoute,
                    BrowseRoute(serverID: server.id,
                                path: path,
                                title: name.removingPercentEncoding ?? name)]
        }

        let remainder = String(path.dropFirst(base.count))
        let components = remainder.split(separator: "/").map(String.init)

        var routes = [rootRoute]
        var accumulated = base == "/" ? "" : base
        for component in components {
            // Collections are addressed with a trailing slash, as their hrefs are.
            accumulated += "/" + component
            routes.append(BrowseRoute(serverID: server.id,
                                      path: accumulated + "/",
                                      title: component.removingPercentEncoding ?? component))
        }
        return routes
    }
}

/// Remembers where you were, so the app reopens there.
enum LastLocation {
    private static let key = "lastLocation.v1"

    struct Value: Codable {
        let serverID: UUID
        let path: String?
    }

    static func save(serverID: UUID, path: String?) {
        guard let data = try? JSONEncoder().encode(Value(serverID: serverID, path: path)) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func load() -> Value? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
