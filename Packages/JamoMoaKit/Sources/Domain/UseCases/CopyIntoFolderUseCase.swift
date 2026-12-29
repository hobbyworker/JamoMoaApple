import Foundation

/// Copies dropped items into a folder, each under a name the folder doesn't hold yet. The copier may write the names
/// in NFD (`FileManager` does) — not worked around: in a watched folder the copy fires the watch, and its own pass
/// composes the names moments later.
///
/// A folder doesn't go into itself, nor into a folder in it: the copy would go into the copy, as deep as a path can be.
///
/// Synchronous and IO-bound — callers hop off the main actor.
public nonisolated struct CopyIntoFolderUseCase: Sendable {
    private let fileSystem: FileSystemGateway
    private let copier: FileCopying

    public init(fileSystem: FileSystemGateway, copier: FileCopying) {
        self.fileSystem = fileSystem
        self.copier = copier
    }

    public func callAsFunction(_ sources: [URL], into destination: URL) -> FolderCopyOutcome {
        // A folder that can't be listed takes nothing in: which names are free there
        // isn't known.
        var existing: TakenNames
        do {
            existing = TakenNames(try fileSystem.rawEntries(inDirectory: destination).map(\.rawName))
        } catch {
            return FolderCopyOutcome(copiedCount: 0, leftOut: 0, failures: sources.map {
                .init(name: $0.lastPathComponent, failure: error)
            })
        }
        var copiedCount = 0
        var leftOut = 0
        var failures: [FolderCopyOutcome.Failure] = []
        for source in sources {
            do throws(FileFailure) {
                // A source that can't be read isn't copied as if it were a file: that failure is its own.
                let isDirectory = try fileSystem.rawEntry(at: source).isDirectory
                let name = Self.availableName(source.lastPathComponent, isDirectory: isDirectory, existing: existing)
                if isDirectory, fileSystem.isInside(destination, folder: source) { throw .goesIntoItself }
                leftOut += try copier.copyItem(at: source, to: destination.appendingPathComponent(name))
                existing.insert(name)
                copiedCount += 1
            } catch {
                failures.append(.init(name: source.lastPathComponent, failure: error))
            }
        }
        return FolderCopyOutcome(copiedCount: copiedCount, leftOut: leftOut, failures: failures)
    }

    /// Finder-style collision avoidance: `이름.txt` → `이름 2.txt` → `이름 3.txt`.
    /// Directories keep their full name (a dot in a folder name is identity,
    /// not an extension — the same rule as ``CopiedName``).
    static func availableName(_ desired: String, isDirectory: Bool, existing: TakenNames) -> String {
        guard existing.contains(desired) else { return desired }
        let base = isDirectory ? desired : (desired as NSString).deletingPathExtension
        let ext = isDirectory ? "" : (desired as NSString).pathExtension
        var counter = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(counter)" : "\(base) \(counter).\(ext)"
            if !existing.contains(candidate) { return candidate }
            counter += 1
        }
    }
}

/// The names a folder holds, as macOS and Windows look one up: the two spellings of a name are one name — `String`
/// compares and hashes them so — and so are two that differ only in case. On a volume that tells the cases apart a free
/// name may be passed over; nothing is lost by that.
nonisolated struct TakenNames: ExpressibleByArrayLiteral {
    private var names: Set<String> = []

    init(_ names: some Sequence<String>) {
        self.names = Set(names.map { $0.lowercased() })
    }

    init(arrayLiteral names: String...) {
        self.init(names)
    }

    func contains(_ name: String) -> Bool {
        names.contains(name.lowercased())
    }

    mutating func insert(_ name: String) {
        names.insert(name.lowercased())
    }
}

/// What a copy into a folder did.
public nonisolated struct FolderCopyOutcome: Sendable {
    /// One item that couldn't be copied, by the name it was dropped with.
    public struct Failure: Sendable {
        public let name: String
        public let failure: FileFailure

        init(name: String, failure: FileFailure) {
            self.name = name
            self.failure = failure
        }
    }

    public var copiedCount: Int
    /// How many sockets, pipes and devices in the copied folders were passed over: they have no contents.
    public var leftOut: Int
    public var failures: [Failure]

    init(copiedCount: Int, leftOut: Int, failures: [Failure]) {
        self.copiedCount = copiedCount
        self.leftOut = leftOut
        self.failures = failures
    }
}
