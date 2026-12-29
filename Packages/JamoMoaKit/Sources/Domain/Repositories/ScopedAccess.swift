import Foundation

/// Use of a file or folder the sandbox granted through a bookmark or a hand-off from another app, held from
/// ``begin(_:)`` until the token ends it.
public nonisolated protocol ScopedAccess: Sendable {
    func begin(_ url: URL) -> ScopedAccessToken
}

/// One held access. ``end()`` gives it back; a token whose access was never granted ends as a no-op.
public nonisolated protocol ScopedAccessToken: Sendable {
    func end()
}
