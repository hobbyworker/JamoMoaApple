import Domain
import Foundation

/// The real thing: app-scoped security bookmarks. Requires the
/// `com.apple.security.files.bookmarks.app-scope` entitlement (both channels).
public nonisolated struct SecurityScopedFolderBookmarks: FolderBookmarking {
    public init() {}

    public func makeBookmark(for url: URL) throws(FileFailure) -> Data {
        do {
            return try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: Place.keys,
                relativeTo: nil
            )
        } catch {
            throw FileFailure(systemError: error)
        }
    }

    public func resolve(_ data: Data, mayAsk: Bool) throws(FileFailure) -> ResolvedFolder {
        var isStale = false
        let url: URL
        do {
            url = try URL(
                resolvingBookmarkData: data,
                options: mayAsk ? [.withSecurityScope] : [.withSecurityScope, .withoutUI],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            throw FileFailure(systemError: error)
        }
        let kept = Place(URL.resourceValues(forKeys: Place.keys, fromBookmarkData: data))
        let found = Place(try? url.resourceValues(forKeys: Place.keys))
        if found.isAnother(than: kept) { throw .volumeGone }
        // One kept before the place went along with it gets it now.
        return ResolvedFolder(url: url, isStale: isStale || kept.number == nil && found.number != nil)
    }

    /// Where a folder is, beyond its path: the server its volume is on, and its number there.
    ///
    /// The system finds a volume that isn't connected by its name too. With the folder's own server away, a share of the
    /// same name on another server answers for it — and a folder at the same path there would be taken for the one
    /// the user chose, for good, and get what is dropped into it.
    struct Place {
        static let keys: Set<URLResourceKey> = [.volumeURLForRemountingKey, .fileIdentifierKey]

        /// The server and the share. `nil` for a disk of this Mac's, and where it isn't known.
        let server: URL?
        let number: UInt64?

        init(_ values: URLResourceValues?) {
            self.init(server: values?.volumeURLForRemounting, number: values?.fileIdentifier)
        }

        init(server: URL?, number: UInt64?) {
            self.server = server
            self.number = number
        }

        /// Whether a folder found here is another one than the folder kept as `kept`. One server can go by several
        /// names — an address, a name on the network — so a folder with the same number is the same one whatever its
        /// server is called.
        func isAnother(than kept: Place) -> Bool {
            guard let number, let keptNumber = kept.number else { return false }
            return number != keptNumber && Self.address(of: server) != Self.address(of: kept.server)
        }

        /// The address without the name one signs in with.
        private static func address(of server: URL?) -> [String]? {
            guard let server else { return nil }
            return [server.scheme ?? "", server.host() ?? "", server.port.map(String.init) ?? "", server.path()]
                .map { $0.lowercased() }
        }
    }
}
