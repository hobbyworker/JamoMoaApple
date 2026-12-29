import Foundation

/// Result of resolving a stored bookmark back to a live URL.
public nonisolated struct ResolvedFolder: Sendable {
    let url: URL
    /// The system rewrote the bookmark (folder moved, volume changes…) — the
    /// caller should mint fresh `bookmarkData` from `url` and persist it.
    let isStale: Bool

    public init(url: URL, isStale: Bool) {
        self.url = url
        self.isStale = isStale
    }
}

/// Bookmark creation and resolution — the way back to a user-picked folder across launches. A port so the
/// watched-folder rules can be tested without real security-scoped bookmarks (which need a real filesystem and the
/// sandbox entitlement).
public nonisolated protocol FolderBookmarking: Sendable {
    func makeBookmark(for url: URL) throws(FileFailure) -> Data
    /// Where the bookmarked folder is now. The system connects a server or a disk image it is on first, when it can.
    /// `mayAsk` lets it put up its own windows for that — a sign-in, a connection that failed.
    func resolve(_ data: Data, mayAsk: Bool) throws(FileFailure) -> ResolvedFolder
}
