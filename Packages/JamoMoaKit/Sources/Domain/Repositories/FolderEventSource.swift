import Foundation

/// What happened under a watched directory. Deliberately carries **no paths**:
/// the event system's path strings can't be trusted for normalization-sensitive
/// decisions, so an event is only ever a trigger — the truth is always a fresh
/// raw-byte rescan through ``FileSystemGateway``.
public nonisolated enum FolderEvent: Sendable, Equatable {
    /// Something under the watched subtree changed (file added, renamed,
    /// removed, written…). Coalesced: a burst of operations lands as one event.
    case contentsChanged
    /// The watched directory *itself* was moved or renamed — its stored path
    /// is stale and the watch must be re-anchored (e.g. by re-resolving the
    /// folder's bookmark, which tracks moves).
    case rootMoved
    /// The watched directory's volume was disconnected under it — a server let go, a disk ejected. Nothing leads to
    /// the directory now. Opening it again would connect what was just let go; the watch goes on, to tell
    /// ``rootBack``.
    case rootGone
    /// The watched directory is there again after ``rootGone``: its volume was connected again, in the same place.
    case rootBack
}

/// Cancellation token for one active watch. `cancel()` is idempotent.
public nonisolated protocol FolderObservation: Sendable {
    func cancel()
}

/// Abstracts "tell me when anything under this directory changes", so the
/// watched-folder engine can run on FSEvents in the app and on a hand-fired
/// fake in tests.
public nonisolated protocol FolderEventSource: Sendable {
    /// Begins watching `url`'s subtree. `onEvent` fires on an arbitrary
    /// queue — hop to the right actor yourself. The watch runs until the
    /// returned token is cancelled. `nil` when the system couldn't start
    /// the watch — nothing will fire.
    func observe(
        _ url: URL,
        onEvent: @escaping @Sendable (FolderEvent) -> Void
    ) -> FolderObservation?
}
