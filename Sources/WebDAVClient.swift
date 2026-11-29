import Foundation

enum WebDAVError: LocalizedError {
    case badURL
    case unauthorized
    case httpStatus(Int)
    case notWebDAV
    case transport(String)

    var errorDescription: String? {
        switch self {
        case .badURL:          return "That server address can't be turned into a valid URL."
        case .unauthorized:    return "Login rejected. Check the username and password."
        case .httpStatus(405): return "The server refused PROPFIND. This path is probably not WebDAV."
        case .httpStatus(404): return "Not found on the server."
        case .httpStatus(let c): return "Server returned HTTP \(c)."
        case .notWebDAV:       return "The response wasn't valid WebDAV XML."
        case .transport(let m): return m
        }
    }
}

final class WebDAVClient: NSObject {
    let server: WebDAVServer
    private let password: String
    private var session: URLSession!

    init(server: WebDAVServer, password: String) {
        self.server = server
        self.password = password
        super.init()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 30
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    /// Sent preemptively: many WebDAV servers reject the unauthenticated probe
    /// outright instead of returning a 401 challenge.
    var authHeaders: [String: String] {
        guard !server.username.isEmpty else { return [:] }
        let raw = "\(server.username):\(password)"
        guard let data = raw.data(using: .utf8) else { return [:] }
        return ["Authorization": "Basic \(data.base64EncodedString())"]
    }

    /// `path` is a percent-encoded absolute path, or nil for the server's base path.
    func url(forPath path: String?) -> URL? {
        guard let base = server.baseURL else { return nil }
        guard let path, !path.isEmpty else { return base }
        var c = URLComponents()
        c.scheme = server.scheme.rawValue
        c.host = server.host.trimmingCharacters(in: .whitespaces)
        c.port = server.port
        c.percentEncodedPath = path
        return c.url
    }

    /// URL with credentials embedded as userinfo.
    ///
    /// libvlc offers no way to set request headers, so Basic auth has to travel
    /// in the URL itself. Only used for the VLC path; AVFoundation gets a proper
    /// Authorization header instead.
    func authenticatedURL(forPath path: String) -> URL? {
        guard var c = url(forPath: path).flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        else { return nil }
        if !server.username.isEmpty {
            c.user = server.username
            if !password.isEmpty { c.password = password }
        }
        return c.url
    }

    func list(path: String? = nil) async throws -> [WebDAVItem] {
        guard let target = url(forPath: path) else { throw WebDAVError.badURL }

        var req = URLRequest(url: target)
        req.httpMethod = "PROPFIND"
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        authHeaders.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        req.httpBody = Self.propfindBody

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let e as URLError {
            throw WebDAVError.transport(Self.describe(e))
        }

        guard let http = response as? HTTPURLResponse else { throw WebDAVError.notWebDAV }
        switch http.statusCode {
        case 200...299: break
        case 401, 403:  throw WebDAVError.unauthorized
        default:        throw WebDAVError.httpStatus(http.statusCode)
        }

        let requestedPath = target.path
        let items = PropfindParser.parse(data)
        guard !items.isEmpty || !data.isEmpty else { throw WebDAVError.notWebDAV }

        // The listing includes the directory itself; drop it.
        return items
            .filter { decodePath($0.href) != decodePath(requestedPath) }
            .sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    private func decodePath(_ s: String) -> String {
        let decoded = s.removingPercentEncoding ?? s
        return decoded.hasSuffix("/") && decoded.count > 1 ? String(decoded.dropLast()) : decoded
    }

    private static func describe(_ e: URLError) -> String {
        switch e.code {
        case .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
             .secureConnectionFailed:
            return "TLS failed. If this server uses a self-signed certificate, enable \"Allow untrusted certificate\" in its settings."
        case .appTransportSecurityRequiresSecureConnection:
            return "Blocked by App Transport Security."
        case .cannotFindHost:    return "Host not found. Check the address."
        case .cannotConnectToHost: return "Couldn't connect. Check the port and that the server is running."
        case .timedOut:          return "Connection timed out."
        case .notConnectedToInternet: return "No network connection."
        default:                 return e.localizedDescription
        }
    }

    private static let propfindBody: Data = """
    <?xml version="1.0" encoding="utf-8"?>
    <propfind xmlns="DAV:">
      <prop>
        <displayname/>
        <resourcetype/>
        <getcontentlength/>
        <getlastmodified/>
        <getcontenttype/>
      </prop>
    </propfind>
    """.data(using: .utf8)!
}

extension WebDAVClient: URLSessionDelegate, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        handle(challenge, completionHandler)
    }

    private func handle(_ challenge: URLAuthenticationChallenge,
                        _ completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let method = challenge.protectionSpace.authenticationMethod

        if method == NSURLAuthenticationMethodServerTrust {
            // Only ever bypassed when the user explicitly opted in for this server.
            guard server.allowUntrustedCertificate,
                  let trust = challenge.protectionSpace.serverTrust else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        // Covers Basic and Digest. Giving up after one failure avoids a retry loop.
        if method == NSURLAuthenticationMethodHTTPBasic || method == NSURLAuthenticationMethodHTTPDigest {
            guard challenge.previousFailureCount == 0, !server.username.isEmpty else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(user: server.username,
                                                            password: password,
                                                            persistence: .forSession))
            return
        }

        completionHandler(.performDefaultHandling, nil)
    }
}
