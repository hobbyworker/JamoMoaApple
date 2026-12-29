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
                includingResourceValuesForKeys: nil,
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
        return ResolvedFolder(url: url, isStale: isStale)
    }
}
