import Foundation

/// One file or folder to put in an archive: where it is on disk, and the path it gets inside the archive.
public nonisolated struct ArchiveEntry: Sendable, Equatable {
    /// Inside the archive — folder names joined by "/", spelled exactly as they are to be written.
    public let path: String
    public let source: URL
    public let isDirectory: Bool

    public init(path: String, source: URL, isDirectory: Bool) {
        self.path = path
        self.source = source
        self.isDirectory = isDirectory
    }
}

/// What making an archive came to.
public nonisolated struct ArchiveOutcome: Sendable, Equatable {
    /// How many names read differently in it than on disk — the ones with characters Windows refuses, not the merely
    /// composed ones.
    public let changedNames: Int
    /// How many sockets, pipes and devices were met on the way and left out: they have no contents.
    public let leftOut: Int

    public init(changedNames: Int, leftOut: Int) {
        self.changedNames = changedNames
        self.leftOut = leftOut
    }
}

/// Why an archive wasn't made. Whichever it is, nothing was left where it was to be saved.
public nonisolated enum ArchiveFailure: Error, Sendable, Equatable {
    /// The task it was made in was cancelled.
    case cancelled
    /// Something that belongs in it couldn't be read. An archive that quietly lacks a file is worse than none.
    case unreadable(path: String, FileFailure)
    /// The archive itself couldn't be written — a full disk, a folder without permission.
    case unwritable(FileFailure)
}
