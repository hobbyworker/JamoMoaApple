import Domain
import Foundation

/// Header-click sorting for ``NormalizationTable``.
///
/// One comparator type serves every sortable column — SwiftUI `Table`
/// requires a single `Sort` generic across a column builder, so the column
/// is a `field` case rather than a per-column type. **Sorting is display
/// only**: conversion always executes in plan order (children before
/// parents — the selection run re-derives it from the plan), so reordering
/// the table can never rename a parent before its children.
///
/// Name/status/path compare from the item itself; kind/size/dates come from
/// ``FileDetails``' sort keys (the table pre-warms them off-main before
/// applying a sort, so `compare` runs cache-hot). Text compares in the user's
/// language through ``FileDetails/collate(_:_:)`` — Finder's ordering, numbers
/// sorted naturally ("파일 2" before "파일 10").
public nonisolated struct ItemSortComparator: SortComparator {
    public enum Field: KeptChoice, Sendable {
        case name, status, kind, size, dateModified, dateCreated, dateAdded, path

        /// Whether sorting by it reads the files' metadata — the kind, the size and the dates; the name, the status
        /// and the path are the row's own.
        public var readsMetadata: Bool {
            switch self {
            case .name, .status, .path: false
            case .kind, .size, .dateModified, .dateCreated, .dateAdded: true
            }
        }

        public var keptName: String {
            switch self {
            case .name: "name"
            case .status: "status"
            case .kind: "kind"
            case .size: "size"
            case .dateModified: "dateModified"
            case .dateCreated: "dateCreated"
            case .dateAdded: "dateAdded"
            case .path: "path"
            }
        }
    }

    public var field: Field
    public var order: SortOrder
    /// Where the metadata columns' keys come from. Not part of the comparator's
    /// identity — two comparators on the same field and order are the same sort.
    let details: FileDetails

    public init(field: Field, order: SortOrder, details: FileDetails) {
        self.field = field
        self.order = order
        self.details = details
    }

    public static func == (lhs: ItemSortComparator, rhs: ItemSortComparator) -> Bool {
        lhs.field == rhs.field && lhs.order == rhs.order
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(field)
        hasher.combine(order)
    }

    public func compare(_ lhs: ItemRow, _ rhs: ItemRow) -> ComparisonResult {
        let result = ascendingCompare(lhs, rhs)
        return order == .forward ? result : result.flipped
    }

    private func ascendingCompare(
        _ lhs: ItemRow, _ rhs: ItemRow
    ) -> ComparisonResult {
        switch field {
        case .name:
            return details.collate(lhs.shownName, rhs.shownName)
        case .status:
            return compareValues(statusRank(lhs), statusRank(rhs))
        case .path:
            return details.collate(lhs.folderPath, rhs.folderPath)
        case .kind:
            return details.collate(details.sortKey(of: lhs).kind ?? "", details.sortKey(of: rhs).kind ?? "")
        case .size:
            // Directories resolve to nil (the table shows them as "--");
            // -1 clusters them together below every real size.
            return compareValues(details.sortKey(of: lhs).size ?? -1,
                                 details.sortKey(of: rhs).size ?? -1)
        case .dateModified:
            return compareValues(details.sortKey(of: lhs).modified ?? .distantPast,
                                 details.sortKey(of: rhs).modified ?? .distantPast)
        case .dateCreated:
            return compareValues(details.sortKey(of: lhs).created ?? .distantPast,
                                 details.sortKey(of: rhs).created ?? .distantPast)
        case .dateAdded:
            return compareValues(details.sortKey(of: lhs).added ?? .distantPast,
                                 details.sortKey(of: rhs).added ?? .distantPast)
        }
    }

    /// Ascending puts what needs attention first: failures, then the rows
    /// the app exists to fix, then done, then nothing-to-do.
    private func statusRank(_ item: ItemRow) -> Int {
        if item.failure != nil { return 0 }
        switch item.state {
        case .decomposed: return 1
        case .composed:   return 2
        case .neutral:    return 3
        }
    }

    private func compareValues<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
        if lhs < rhs { return .orderedAscending }
        if lhs > rhs { return .orderedDescending }
        return .orderedSame
    }
}

/// `nonisolated` because `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` would
/// otherwise make this extension `@MainActor`, out of reach of the
/// `nonisolated` comparator above — a warning in Swift 5 mode, an error in 6.
private nonisolated extension ComparisonResult {
    var flipped: ComparisonResult {
        switch self {
        case .orderedAscending:  return .orderedDescending
        case .orderedDescending: return .orderedAscending
        case .orderedSame:       return .orderedSame
        }
    }
}

/// What the screens show of a file besides its name — the Domain's ``FileMetadata``.
public nonisolated struct FileInfo: Sendable, Equatable {
    /// The kind as the file manager words it ("JPEG image").
    public var kind: String?
    /// Bytes on disk — `nil` for a folder.
    public var size: Int?
    public var modified: Date?
    public var created: Date?
    /// When the file was put in its folder.
    public var added: Date?

    init(kind: String? = nil, size: Int? = nil, modified: Date? = nil, created: Date? = nil,
                added: Date? = nil) {
        self.kind = kind
        self.size = size
        self.modified = modified
        self.created = created
        self.added = added
    }

    init(_ metadata: FileMetadata) {
        self.init(kind: metadata.kind, size: metadata.size, modified: metadata.modified,
                  created: metadata.created, added: metadata.added)
    }
}

/// The user's language as the lists show it: how text sorts — Finder's order —
/// and the locale, calendar and time zone dates are written in. The
/// composition root hands over the user's own; a test, fixed ones.
public nonisolated struct ListLocale: Sendable {
    let locale: Locale
    let calendar: Calendar
    let timeZone: TimeZone
    let collate: @Sendable (String, String) -> ComparisonResult

    public init(locale: Locale, calendar: Calendar, timeZone: TimeZone,
                collate: @escaping @Sendable (String, String) -> ComparisonResult) {
        self.locale = locale
        self.calendar = calendar
        self.timeZone = timeZone
        self.collate = collate
    }
}

/// What the tables show of a row's file besides its name, and how they sort
/// it: the metadata, read through the Domain's ``ReadFileMetadataUseCase``,
/// and the user's language (``ListLocale``).
///
/// Two ways to the metadata. ``current(of:)`` reads afresh — what a cell shows
/// each time it appears. ``sortKey(of:)`` reads once per URL and keeps it —
/// without that a 50k-row sort would read every file O(n log n) times. Keyed
/// by URL, so a rename naturally misses on the new URL and reads again; stale
/// keys for dead URLs just age out with the session.
///
/// `@unchecked Sendable`: the only mutable state, the key store, is touched
/// under `lock` alone — the sort reads it off-main while cells read on main.
public nonisolated final class FileDetails: @unchecked Sendable {
    private let readMetadata: ReadFileMetadataUseCase
    private let language: ListLocale
    private var sortKeys: [URL: FileInfo] = [:]
    private let lock = NSLock()

    public init(readMetadata: ReadFileMetadataUseCase, language: ListLocale) {
        self.readMetadata = readMetadata
        self.language = language
    }

    /// Two texts in the user's order.
    func collate(_ lhs: String, _ rhs: String) -> ComparisonResult {
        language.collate(lhs, rhs)
    }

    /// A date's longest-first display forms (``DateAbbreviation``) in the user's
    /// locale, calendar and time zone.
    public func dateVariants(of date: Date) -> [String] {
        DateAbbreviation.variants(of: date, locale: language.locale, calendar: language.calendar,
                                  timeZone: language.timeZone)
    }

    /// Read afresh — `nil` when the file can't be read. A folder has no size here, like Finder's "--".
    public func current(of item: ItemRow) -> FileInfo? {
        readMetadata(item.url).map { info(of: item, from: $0) }
    }

    /// A size as the lists show it, in the user's language: Finder's file sizes ("1.2 MB").
    public func sizeText(_ bytes: Int) -> String {
        ByteCountFormatStyle(style: .file, locale: language.locale).format(Int64(bytes))
    }

    /// What is shown of `item`, from what was read: a folder's size isn't — it would take a walk through all it holds.
    private func info(of item: ItemRow, from metadata: FileMetadata) -> FileInfo {
        var info = FileInfo(metadata)
        if item.isDirectory { info.size = nil }
        return info
    }

    /// Read once per URL and kept. Folders have no size here, like Finder's
    /// "--"; an unreadable file has no keys at all.
    public func sortKey(of item: ItemRow) -> FileInfo {
        lock.lock()
        if let cached = sortKeys[item.url] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        // Read outside the lock — a read can be slow (network volume) and
        // concurrent readers for the same URL are harmless (same value).
        let info = readMetadata(item.url).map { self.info(of: item, from: $0) } ?? FileInfo()

        lock.lock()
        sortKeys[item.url] = info
        lock.unlock()
        return info
    }

    /// Test seam: plant a sort key without reading anything.
    func seed(_ info: FileInfo, for url: URL) {
        lock.lock()
        sortKeys[url] = info
        lock.unlock()
    }
}
