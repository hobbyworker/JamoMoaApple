import Domain
import Foundation

/// ``ScopedAccess`` through the sandbox's security scope. A URL that carries no scope (one the app can already
/// reach, or a test's) grants nothing, and its token ends as a no-op.
public nonisolated struct SecurityScopedAccess: ScopedAccess {
    public init() {}

    public func begin(_ url: URL) -> ScopedAccessToken {
        SecurityScopeToken(url: url, isGranted: url.startAccessingSecurityScopedResource())
    }
}

private nonisolated struct SecurityScopeToken: ScopedAccessToken {
    let url: URL
    let isGranted: Bool

    func end() {
        if isGranted { url.stopAccessingSecurityScopedResource() }
    }
}
