import Foundation

/// Puts names on the clipboard — one per line, in one write.
@MainActor
public struct CopyNamesUseCase {
    private let clipboard: Clipboard

    public init(clipboard: Clipboard) {
        self.clipboard = clipboard
    }

    public func callAsFunction(_ names: [String]) {
        clipboard.copy(names.joined(separator: "\n"))
    }
}

/// Shows files where they are, in the file manager, every one of them selected.
@MainActor
public struct RevealFilesUseCase {
    private let revealer: FileRevealing

    public init(revealer: FileRevealing) {
        self.revealer = revealer
    }

    public func callAsFunction(_ urls: [URL]) {
        revealer.reveal(urls)
    }
}

/// What the system says about a file besides its name.
public nonisolated struct ReadFileMetadataUseCase: Sendable {
    private let reader: FileMetadataReading

    public init(reader: FileMetadataReading) {
        self.reader = reader
    }

    /// `nil` when the file can't be read (gone, no permission).
    public func callAsFunction(_ url: URL) -> FileMetadata? {
        reader.metadata(of: url)
    }
}

/// Takes hold of the sandbox's access to files the user handed over, for as long as they may still be renamed. What
/// needs it depends on the system and the way the files came: on macOS 14 a file picked in the open panel can be read
/// without it, but not renamed. For the rest it grants nothing and costs nothing.
public nonisolated struct HoldAccessUseCase: Sendable {
    private let access: ScopedAccess

    public init(access: ScopedAccess) {
        self.access = access
    }

    public func callAsFunction(_ urls: [URL]) -> HeldAccess {
        HeldAccess(tokens: urls.map(access.begin))
    }
}

/// The access ``HoldAccessUseCase`` took, until ``end()`` gives it back.
public nonisolated struct HeldAccess: Sendable {
    fileprivate let tokens: [ScopedAccessToken]

    public func end() {
        for token in tokens { token.end() }
    }
}

/// Brings what the app is doing with files to an end it can be left at, for an app about to quit: a rename under way is
/// finished, a copy or an archive that isn't whole is taken away, and nothing else begins.
public nonisolated struct EndFileWorkUseCase: Sendable {
    private let fileSystem: FileSystemGateway
    private let copier: FileCopying
    private let archive: ArchiveWriting

    public init(fileSystem: FileSystemGateway, copier: FileCopying, archive: ArchiveWriting) {
        self.fileSystem = fileSystem
        self.copier = copier
        self.archive = archive
    }

    public func callAsFunction() {
        fileSystem.endRenames()
        copier.abandonCopies()
        archive.abandonArchives()
    }
}
