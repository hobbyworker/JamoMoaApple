import Foundation

/// Makes an archive of files and folders whose names read right on other systems — each folder whole, every name as
/// ``PortableName`` has it. Nothing on disk is renamed: only the names in the archive are.
///
/// Two names in a folder that differ on disk can come out the same — to Windows, where two that differ only in case are
/// one. One that has nothing but its form changed keeps the name, and the others are numbered.
///
/// The file manager's own archives don't do for this: it writes the names decomposed, whatever form they have on disk,
/// and doesn't mark them as Unicode.
///
/// What goes in:
/// - everything in a folder, hidden files too — but not what only a Mac has a use for (``RawEntry/isMacOnly``). Such a
///   file handed over by itself goes in: whoever picked it wants it;
/// - an app (`.app`) whole, with the names inside it untouched — its signature covers them. Its own name is composed;
/// - not a socket, a pipe or a device (``RawEntry/isSpecialFile``), wherever it is: it has no contents. How many were
///   left out is told (``ArchiveOutcome/leftOut``), and an archive of nothing else isn't made.
///
/// Synchronous and IO-bound — callers hop off the main actor.
public nonisolated struct CompressFilesUseCase: Sendable {
    private let fileSystem: FileSystemGateway
    private let archive: ArchiveWriting

    public init(fileSystem: FileSystemGateway, archive: ArchiveWriting) {
        self.fileSystem = fileSystem
        self.archive = archive
    }

    /// Makes an archive of `urls` at `destination`, and tells what it came to. With nothing in `urls` that can go into
    /// one, none is made (``FileFailure/Cause/hasNoContents``).
    public func callAsFunction(
        _ urls: [URL], to destination: URL, onProgress: @escaping (Double) -> Void = { _ in }
    ) throws(ArchiveFailure) -> ArchiveOutcome {
        var walk = Walk(destination: destination)
        var given: [(entry: RawEntry, url: URL)] = []
        for url in urls {
            let entry = try entry(at: url)
            if entry.isSpecialFile { walk.leftOut += 1 } else { given.append((entry, url)) }
        }
        // Nothing handed over can go into an archive: none is made.
        if given.isEmpty, let first = urls.first { throw .unreadable(path: first.path, .hasNoContents) }
        for (index, name) in names(of: given.map(\.entry), areOfOneFolder: false).enumerated() {
            try append(given[index].entry, at: given[index].url, as: name, keepsNames: false, to: &walk)
        }
        try archive.write(walk.entries, to: destination, onProgress: onProgress)
        return ArchiveOutcome(changedNames: walk.changedNames, leftOut: walk.leftOut)
    }

    /// The filename extension its archives take, without the dot.
    public var archiveExtension: String { archive.fileExtension }

    /// The name to suggest for an archive of `urls`: the one item's own name, or `several` for more than one — never the
    /// name of a file that is going into it, which saving would replace.
    public func suggestedName(for urls: [URL], several: String) -> String {
        let stem: String
        if let only = urls.first, urls.count == 1 {
            let entry = try? fileSystem.rawEntry(at: only)
            let name = PortableName.of(entry?.rawName ?? only.lastPathComponent)
            // A dot in a folder's name is part of it, not an extension.
            stem = entry?.isDirectory == true ? name : (name as NSString).deletingPathExtension
        } else {
            stem = several
        }
        return CopyIntoFolderUseCase.availableName("\(stem).\(archiveExtension)", isDirectory: false,
                                                   existing: TakenNames(urls.map(\.lastPathComponent)))
    }

    /// What a walk over the files has gathered.
    private struct Walk {
        let destination: URL
        var entries: [ArchiveEntry] = []
        var changedNames = 0
        var leftOut = 0
    }

    /// Adds `entry` at `path` in the archive, and everything in it when it is a folder.
    private func append(_ entry: RawEntry, at url: URL, as path: String, keepsNames: Bool,
                        to walk: inout Walk) throws(ArchiveFailure) {
        if Task.isCancelled { throw .cancelled }
        if !keepsNames, PortableName.changesText(of: entry.rawName) { walk.changedNames += 1 }
        walk.entries.append(ArchiveEntry(path: path, source: url, isDirectory: entry.isDirectory))
        guard entry.isDirectory else { return }

        let keepsNamesInside = keepsNames || entry.isAppBundle
        let inside = try children(of: url)
        walk.leftOut += inside.count(where: \.isSpecialFile)
        let children = inside.sorted(by: { $0.rawName < $1.rawName }).filter { child in
            if child.isSpecialFile || (child.isMacOnly && !keepsNamesInside) { return false }
            return !isReplaced(child, in: url, by: walk.destination)
        }
        let names = keepsNamesInside ? children.map(\.rawName) : names(of: children, areOfOneFolder: true)
        for (child, name) in zip(children, names) {
            try append(child, at: url.entry(named: child.rawName, isDirectory: child.isDirectory),
                       as: path + "/" + name, keepsNames: keepsNamesInside, to: &walk)
        }
    }

    /// The names entries beside each other have in the archive, in their order. A folder that holds two names which
    /// differ only in case is on a volume that tells them apart, and whoever put them there meant to: they are kept.
    /// Entries handed over from here and there never were beside each other.
    private func names(of entries: [RawEntry], areOfOneFolder: Bool) -> [String] {
        var names = entries.map { PortableName.of($0.rawName) }
        let changesText = entries.map { PortableName.changesText(of: $0.rawName) }
        var kept: Set<String> = []
        var twins: [Int] = []
        for index in entries.indices where !changesText[index] {
            let name = areOfOneFolder ? names[index] : names[index].lowercased()
            if !kept.insert(name).inserted { twins.append(index) }
        }
        var taken = TakenNames(kept)
        for index in twins + entries.indices.filter({ changesText[$0] }) {
            names[index] = CopyIntoFolderUseCase.availableName(names[index], isDirectory: entries[index].isDirectory,
                                                               existing: taken)
            taken.insert(names[index])
        }
        return names
    }

    /// Whether `child` of `folder` is the file the archive is going to replace — one saved over an older one in the
    /// folder it is made of: the old one doesn't go into the new. Its name may be told in another case than the volume
    /// has it in, and the way to it by another path.
    private func isReplaced(_ child: RawEntry, in folder: URL, by destination: URL) -> Bool {
        guard !child.isDirectory,
              child.rawName.caseInsensitiveCompare(destination.path.folderAndName.name) == .orderedSame,
              fileSystem.isSameItem(folder, destination.deletingLastPathComponent())
        else { return false }
        return fileSystem.isSameItem(folder.entry(named: child.rawName, isDirectory: false), destination)
    }

    private func entry(at url: URL) throws(ArchiveFailure) -> RawEntry {
        do {
            return try fileSystem.rawEntry(at: url)
        } catch {
            throw .unreadable(path: url.path, error)
        }
    }

    private func children(of url: URL) throws(ArchiveFailure) -> [RawEntry] {
        do {
            return try fileSystem.rawEntries(inDirectory: url)
        } catch {
            throw .unreadable(path: url.path, error)
        }
    }
}
