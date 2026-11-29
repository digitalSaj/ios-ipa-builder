import Foundation

/// Streaming parser for a PROPFIND multistatus body.
///
/// Servers disagree wildly on namespace prefixes — `D:`, `d:`, `lp1:`, or none
/// at all — so every element is matched on its local name only.
final class PropfindParser: NSObject, XMLParserDelegate {

    static func parse(_ data: Data) -> [WebDAVItem] {
        let p = PropfindParser()
        let parser = XMLParser(data: data)
        parser.delegate = p
        parser.shouldProcessNamespaces = false
        parser.parse()
        return p.items
    }

    private var items: [WebDAVItem] = []
    private var text = ""

    // Current <response> accumulator.
    private var href: String?
    private var displayName: String?
    private var contentLength: Int64?
    private var lastModified: Date?
    private var contentType: String?
    private var isCollection = false
    private var inResponse = false

    /// Strips any namespace prefix: "D:getcontentlength" -> "getcontentlength".
    private func local(_ name: String) -> String {
        guard let i = name.lastIndex(of: ":") else { return name.lowercased() }
        return String(name[name.index(after: i)...]).lowercased()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        text = ""
        switch local(elementName) {
        case "response":
            inResponse = true
            href = nil; displayName = nil; contentLength = nil
            lastModified = nil; contentType = nil; isCollection = false
        case "collection":
            if inResponse { isCollection = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        defer { text = "" }
        guard inResponse else { return }

        switch local(elementName) {
        case "href":
            // Some servers return a full URL rather than a bare path.
            if href == nil {
                href = URLComponents(string: value)?.percentEncodedPath.nilIfEmpty ?? value
            }
        case "displayname":
            if !value.isEmpty { displayName = value }
        case "getcontentlength":
            if let n = Int64(value) { contentLength = n }
        case "getlastmodified":
            lastModified = Self.date(from: value)
        case "getcontenttype":
            if !value.isEmpty { contentType = value }
        case "response":
            finishResponse()
            inResponse = false
        default:
            break
        }
    }

    private func finishResponse() {
        guard let href, !href.isEmpty else { return }

        let name: String = {
            if let displayName, !displayName.isEmpty { return displayName }
            let trimmed = href.hasSuffix("/") ? String(href.dropLast()) : href
            let last = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
            return last.removingPercentEncoding ?? last
        }()

        // A trailing slash is itself a strong collection signal.
        let directory = isCollection || href.hasSuffix("/")

        items.append(WebDAVItem(href: href,
                                name: name,
                                isDirectory: directory,
                                size: directory ? nil : contentLength,
                                contentType: contentType,
                                modified: lastModified))
    }

    // MARK: - Date parsing

    private static let rfc1123: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    private static let iso8601: ISO8601DateFormatter = ISO8601DateFormatter()

    private static func date(from s: String) -> Date? {
        guard !s.isEmpty else { return nil }
        return rfc1123.date(from: s) ?? iso8601.date(from: s)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
