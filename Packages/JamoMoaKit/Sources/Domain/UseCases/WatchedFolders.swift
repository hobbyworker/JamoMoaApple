import Foundation

/// The watched-folder list's rules, kept through ``WatchedFolderStore``: one entry per folder path, each reached again
/// through its bookmark, and a refreshed bookmark or a moved folder's new path saved the moment the system reports
/// one. Every change takes the current list and returns the new one, already saved — except over a kept list that
/// can't be read, which is never written over (see ``keep(_:)``). An open folder is watched through
/// ``FolderEventSource``.
public nonisolated struct WatchedFolders: Sendable {
    private let store: WatchedFolderStore
    private let bookmarks: FolderBookmarking
    private let access: ScopedAccess
    private let events: FolderEventSource
    private let newID: @Sendable () -> UUID

    /// - Parameter newID: a newly added folder's identity — handed in, like the clock.
    public init(store: WatchedFolderStore, bookmarks: FolderBookmarking, access: ScopedAccess,
                events: FolderEventSource, newID: @escaping @Sendable () -> UUID) {
        self.store = store
        self.bookmarks = bookmarks
        self.access = access
        self.events = events
        self.newID = newID
    }

    /// The list as last saved. Throws when what is kept can't be read — and then nothing is written over it.
    public func load() throws(StoreFailure) -> [WatchedFolder] {
        try store.load()
    }

    /// How many folders of the list as last saved couldn't be read while the rest could. They stay in the list as they
    /// were written, and aren't watched.
    public func unreadableCount() -> Int {
        store.unreadableCount()
    }

    /// Adds the folder at `url` — picked in an open panel, whose grant is what makes the bookmark creatable — or finds
    /// the entry already there for its path. `String ==` folds NFC/NFD, matching APFS, so the same folder picked
    /// through either form is one entry. Returns the list and the folder's id; `added` is `false` for an existing
    /// entry, and then nothing was saved.
    public func add(
        _ url: URL,
        to folders: [WatchedFolder]
    ) throws(FileFailure) -> (folders: [WatchedFolder], id: UUID, added: Bool) {
        if let existing = folders.first(where: { $0.lastKnownPath == url.path }) {
            return (folders, existing.id, false)
        }
        let folder = WatchedFolder(id: newID(), bookmarkData: try bookmarks.makeBookmark(for: url),
                                   lastKnownPath: url.path)
        let updated = folders + [folder]
        keep(updated)
        return (updated, folder.id, true)
    }

    /// Drops a folder from the list. Nothing on disk is touched — remove, never delete.
    public func remove(_ id: UUID, from folders: [WatchedFolder]) -> [WatchedFolder] {
        let updated = folders.filter { $0.id != id }
        keep(updated)
        return updated
    }

    /// Turns watching on or off for a folder. `nil` when nothing changed — no such folder, or it already is.
    public func setEnabled(_ enabled: Bool, for id: UUID, in folders: [WatchedFolder]) -> [WatchedFolder]? {
        change(id, in: folders) { folder in
            guard folder.isEnabled != enabled else { return false }
            folder.isEnabled = enabled
            return true
        }
    }

    /// Whether a folder's subfolders are walked. `nil` when nothing changed.
    public func setRecursesIntoSubfolders(
        _ recurses: Bool,
        for id: UUID,
        in folders: [WatchedFolder]
    ) -> [WatchedFolder]? {
        change(id, in: folders) { folder in
            guard folder.recursesIntoSubfolders != recurses else { return false }
            folder.recursesIntoSubfolders = recurses
            return true
        }
    }

    /// Opens a folder for use: resolves its bookmark and takes the sandbox access, which the returned token holds
    /// until it ends. While holding it, a bookmark the system calls stale is minted again (the folder moved, the
    /// volume changed), and a folder found at a new path gets that path — ``takeUp(_:in:)`` keeps both. Throws when
    /// the bookmark no longer resolves — the folder was deleted, its volume is gone.
    ///
    /// It can take long, so callers hop off the main actor: for a folder on a server that isn't connected the system
    /// connects it first, and answers only when that is done, or given up. `mayAsk` lets the system put up a window
    /// for it — a sign-in, a failed connection — which belongs only where the user just asked for the folder.
    public func open(_ folder: WatchedFolder, mayAsk: Bool) throws(FileFailure) -> OpenedWatchedFolder {
        let resolved = try bookmarks.resolve(folder.bookmarkData, mayAsk: mayAsk)
        let token = access.begin(resolved.url)

        var refreshed = folder
        if resolved.isStale, let fresh = try? bookmarks.makeBookmark(for: resolved.url) {
            refreshed.bookmarkData = fresh
        }
        if resolved.url.path != folder.lastKnownPath {
            refreshed.lastKnownPath = resolved.url.path
        }

        return OpenedWatchedFolder(url: resolved.url, access: FolderAccess(token), folder: refreshed)
    }

    /// Keeps what opening a folder found new — its bookmark, its path — and nothing else: its choices may have been
    /// changed while it was being opened. Returns the list, saved when something was new.
    public func takeUp(_ opened: OpenedWatchedFolder, in folders: [WatchedFolder]) -> [WatchedFolder] {
        change(opened.folder.id, in: folders) { folder in
            let before = folder
            folder.bookmarkData = opened.folder.bookmarkData
            folder.lastKnownPath = opened.folder.lastKnownPath
            return folder != before
        } ?? folders
    }

    /// Starts watching the subtree at `url` — an opened folder's. `onEvent` fires on an arbitrary queue; an event is only
    /// a trigger, the truth is always a fresh scan. The watch runs until the returned one is cancelled. `nil` when the
    /// system couldn't start it: the folder is open and can be scanned, and nothing tells when it changes.
    public func watch(_ url: URL, onEvent: @escaping @Sendable (FolderEvent) -> Void) -> FolderWatch? {
        events.observe(url, onEvent: onEvent).map(FolderWatch.init)
    }

    /// Saves the list whole — over a kept list that can be read. One that can't is left as it is: another build may
    /// have written it, and this list would take its folders' place. The change then lasts while the app runs.
    private func keep(_ folders: [WatchedFolder]) {
        guard (try? store.load()) != nil else { return }
        store.save(folders)
    }

    private func change(
        _ id: UUID,
        in folders: [WatchedFolder],
        _ mutate: (inout WatchedFolder) -> Bool
    ) -> [WatchedFolder]? {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return nil }
        var updated = folders
        guard mutate(&updated[index]) else { return nil }
        keep(updated)
        return updated
    }
}

/// A watched folder ready for use: where it is now, the access that lets the app into it, and its entry with any
/// refreshed bookmark or path.
public nonisolated struct OpenedWatchedFolder: Sendable {
    public let url: URL
    public let access: FolderAccess
    public let folder: WatchedFolder

    init(url: URL, access: FolderAccess, folder: WatchedFolder) {
        self.url = url
        self.access = access
        self.folder = folder
    }
}

/// The sandbox access an opened folder holds, until ``end()`` gives it back.
public nonisolated struct FolderAccess: Sendable {
    private let token: ScopedAccessToken

    init(_ token: ScopedAccessToken) {
        self.token = token
    }

    public func end() {
        token.end()
    }
}

/// A live watch on a folder's subtree, until ``cancel()``. Cancelling twice is harmless.
public nonisolated struct FolderWatch: Sendable {
    private let observation: FolderObservation

    init(_ observation: FolderObservation) {
        self.observation = observation
    }

    public func cancel() {
        observation.cancel()
    }
}
