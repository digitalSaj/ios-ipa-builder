import Foundation

/// Sort order for a folder listing. Persisted across launches.
enum SortOrder: String, CaseIterable, Identifiable {
    case nameAZ
    case nameZA
    case dateNewest
    case dateOldest

    static let storageKey = "folderSortOrder"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .nameAZ:     return "Name (A–Z)"
        case .nameZA:     return "Name (Z–A)"
        case .dateNewest: return "Date (newest first)"
        case .dateOldest: return "Date (oldest first)"
        }
    }

    var symbol: String {
        switch self {
        case .nameAZ:     return "textformat.abc"
        case .nameZA:     return "textformat.abc"
        case .dateNewest: return "calendar.badge.clock"
        case .dateOldest: return "calendar"
        }
    }

    var isByDate: Bool { self == .dateNewest || self == .dateOldest }

    /// Folders always group above files, in every mode — matching Files.app and
    /// keeping navigation predictable when you flip the order.
    func sort(_ items: [WebDAVItem]) -> [WebDAVItem] {
        items.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }

            switch self {
            case .nameAZ:
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .nameZA:
                return a.name.localizedStandardCompare(b.name) == .orderedDescending
            case .dateNewest, .dateOldest:
                // Undated entries sink to the bottom rather than cluster at 1970.
                switch (a.modified, b.modified) {
                case let (x?, y?):
                    if x == y { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
                    return self == .dateNewest ? x > y : x < y
                case (nil, nil):
                    return a.name.localizedStandardCompare(b.name) == .orderedAscending
                case (nil, _):
                    return false
                case (_, nil):
                    return true
                }
            }
        }
    }
}
