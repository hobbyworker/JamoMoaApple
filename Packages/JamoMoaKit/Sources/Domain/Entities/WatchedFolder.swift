import Foundation

/// One user-designated auto-compose folder, as kept between launches: the way back to it, whether it is on, whether
/// its subfolders are walked, and where it was last found. Everything that only lasts while the app runs — the live
/// watch, the latest scan — belongs to whoever runs the folder.
public nonisolated struct WatchedFolder: Identifiable, Equatable, Sendable {
    public let id: UUID
    /// Security-scoped bookmark — the only sandbox-legal way to keep access
    /// to a user-picked folder across launches. Machine-specific, which is
    /// why the watched-folder list is deliberately *not* part of settings
    /// export and import (``SettingsTransfer``).
    public var bookmarkData: Data
    /// Off = keep the folder in the list but stop watching/converting.
    public var isEnabled: Bool
    /// Walk into subfolders (the watched folder is an explicit opt-in, so
    /// deep conversion defaults on — unlike the selection-only Finder
    /// services, whose surprise factor drove the opposite default).
    public var recursesIntoSubfolders: Bool
    /// Last successfully-resolved absolute path. Display + dedupe only —
    /// access always goes through the freshly-resolved bookmark URL.
    public var lastKnownPath: String

    public init(
        id: UUID,
        bookmarkData: Data,
        isEnabled: Bool = true,
        recursesIntoSubfolders: Bool = true,
        lastKnownPath: String
    ) {
        self.id = id
        self.bookmarkData = bookmarkData
        self.isEnabled = isEnabled
        self.recursesIntoSubfolders = recursesIntoSubfolders
        self.lastKnownPath = lastKnownPath
    }
}
