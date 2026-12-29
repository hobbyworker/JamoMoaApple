import Domain
import Foundation

/// An in-memory ``FileSystemGateway`` for exercising the use cases without
/// touching the real disk.
///
/// It mimics APFS's two relevant traits:
/// - **normalization-insensitive lookup** — entries are keyed by `String`, whose
///   hashing/equality already fold NFC and NFD together, so an NFD path finds an
///   NFC-stored entry just like the real filesystem;
/// - **normalization-preserving storage** — each entry keeps its exact path
///   string, so `rawEntry`/`rawEntries` can hand back the precise bytes.
public final class InMemoryFileSystem: FileSystemGateway, @unchecked Sendable {
    private struct Node {
        var path: String          // exact, byte-preserving
        var isDirectory: Bool
        /// The file system's hidden flag — a dot at the start of the name hides an entry by itself.
        var hasHiddenFlag: Bool
        /// A socket, a pipe or a device.
        var isSpecialFile = false
        var rawName: String { (path as NSString).lastPathComponent }
    }

    /// Keyed by `Node.path`; `String` hashing gives the normalization-insensitive
    /// lookup, while `Node.path` retains the exact scalars.
    private var nodes: [String: Node] = [:]

    /// Directories whose *listing* fails (mimics an EACCES folder — the entry
    /// itself is readable, its contents are not). See ``failListing(of:)``.
    private var unlistableDirectories: Set<String> = []

    public init() {}

    /// Registers an entry. Intermediate parent directories are *not* created
    /// automatically — register them explicitly when a test needs them.
    public func add(_ path: String, isDirectory: Bool = false, hasHiddenFlag: Bool = false,
                    isSpecialFile: Bool = false) {
        nodes[path] = Node(path: path, isDirectory: isDirectory, hasHiddenFlag: hasHiddenFlag,
                           isSpecialFile: isSpecialFile)
    }

    /// Makes ``rawEntries(inDirectory:)`` throw for `path`, the way a folder
    /// the sandbox can't read into does.
    public func failListing(of path: String) {
        unlistableDirectories.insert(path)
    }

    /// Entries whose ``rename(_:in:to:)`` fails (mimics EPERM/EROFS).
    private var unrenamablePaths: [String: FileFailure] = [:]

    /// How many renames were asked for, the ones that failed included.
    public private(set) var askedRenameCount = 0

    /// Makes ``rename(_:in:to:)`` throw for `path`, the way a read-only or
    /// permission-denied entry does.
    public func failRename(of path: String, with failure: FileFailure = .fake(.fileWriteNoPermission)) {
        unrenamablePaths[path] = failure
    }

    /// The longest way, in bytes, an entry's download mark is reached by: a rename where it is longer throws
    /// (``FileFailure/Cause/losesDownloadMark``), as macOS 14 has it. `nil`: no entry has a mark.
    public var longestWayToAMark: Int?

    /// What happens in the middle of reading a folder's entries.
    public var whileListing: @Sendable () -> Void = {}

    /// Takes the entry at `path` away, with everything in it.
    public func remove(_ path: String) {
        nodes = nodes.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
    }

    /// Folders standing for a volume that decides the form of a name itself (``RawEntry/nameKeeping``). See
    /// ``keepNamesInOwnForm(under:declared:)``.
    private var ownFormRoots: [(path: String, declared: NameKeeping, readsComposed: Bool)] = []

    /// Makes everything under `path` behave as on a volume that decides the form of a name itself: every name reads
    /// decomposed whatever was stored — composed with `readingComposed` — and a rename from one form of a name to
    /// the other changes nothing. `declared` is what the entries say of their volume, as a FAT volume's
    /// (``NameKeeping/composed``) or a Mac OS Extended one's (``NameKeeping/decomposed``) do —
    /// or something that turns out wrong once a rename is read back (``NameKeeping/spellingsApart``).
    public func keepNamesInOwnForm(under path: String, declared: NameKeeping, readingComposed: Bool = false) {
        ownFormRoots.append((path, declared, readingComposed))
    }

    /// Folders standing for a volume where a rename from one spelling of a name to the other might cost the item. See
    /// ``declareUnsafeToRename(under:)``.
    private var unsafeRoots: [String] = []

    /// Makes everything under `path` say so of its volume (``NameKeeping/unsafeToRename``), and a rename there from
    /// one spelling of a name to the other lose the entry. Names are stored and read as written, as everywhere else
    /// here.
    public func declareUnsafeToRename(under path: String) {
        unsafeRoots.append(path)
    }

    /// Folders standing for a volume that keeps the two spellings of a name apart. See
    /// ``keepSpellingsApart(under:)``.
    private var apartRoots: [String] = []

    /// Makes everything under `path` behave as on a volume where the two spellings of a name are two names
    /// (``NameKeeping/spellingsApart``): an entry is found only under the exact scalars it is stored with — the way
    /// to it included — and says so of its volume. Names are stored and read as written, as everywhere else here.
    public func keepSpellingsApart(under path: String) {
        apartRoots.append(path)
    }

    /// Entries that share another one's name. See ``addTwin(ofEntryAt:)``.
    private var twins: [Node] = []

    /// Adds a second entry with the name of the one at `path`, stored in the other form by another system: a folder's
    /// listing shows both, and a lookup or a rename under either spelling reaches only the first.
    public func addTwin(ofEntryAt path: String) {
        guard let node = nodes[path] else { return }
        twins.append(node)
    }

    /// The folder the entry at `path` is in. Not by `Character`: a name may start with a combining mark, which makes
    /// one character with the slash before it.
    private static func folder(of path: String) -> String {
        String(path.unicodeScalars.prefix(upTo: path.unicodeScalars.lastIndex(of: "/") ?? path.unicodeScalars.startIndex))
    }

    private func isApart(_ path: String) -> Bool {
        apartRoots.contains { path.hasPrefix($0 + "/") }
    }

    /// The entry at `path` — under either spelling, except where the spellings are kept apart.
    private func node(at path: String) -> Node? {
        guard let node = nodes[path] else { return nil }
        if isApart(node.path), !node.path.unicodeScalars.elementsEqual(path.unicodeScalars) { return nil }
        return node
    }

    /// How many renames reached the store — a rename the volume swallowed included.
    public private(set) var renameCount = 0

    private func ownFormRoot(of path: String) -> (path: String, declared: NameKeeping, readsComposed: Bool)? {
        ownFormRoots.first { path.hasPrefix($0.path + "/") }
    }

    private func entry(for node: Node) -> RawEntry {
        let volume = ownFormRoot(of: node.path)
        let name = switch volume?.readsComposed {
        case nil:   node.rawName
        case true?: node.rawName.precomposedStringWithCanonicalMapping
        case false?: node.rawName.decomposedStringWithCanonicalMapping
        }
        let isUnsafe = unsafeRoots.contains { node.path.hasPrefix($0 + "/") }
        return RawEntry(rawName: name,
                        isDirectory: node.isDirectory,
                        hasHiddenFlag: node.hasHiddenFlag,
                        nameKeeping: isApart(node.path) ? .spellingsApart
                            : volume?.declared ?? (isUnsafe ? .unsafeToRename : .asWritten),
                        isSpecialFile: node.isSpecialFile)
    }

    /// `true` only when an entry exists *and* its stored bytes match `path` exactly.
    public func exists(_ path: String) -> Bool {
        guard let node = nodes[path] else { return false }
        return Array(node.path.unicodeScalars) == Array(path.unicodeScalars)
    }

    /// Makes every entry be found in any case, as on a Mac's own disk — unlike here otherwise.
    public var ignoresCase = false

    /// Whether ``endRenames()`` was called; a rename asked for after it fails.
    public private(set) var hasEndedRenames = false

    // MARK: - FileSystemGateway

    public func rawEntry(at url: URL) throws(FileFailure) -> RawEntry {
        guard let node = node(at: url.path) else { throw .fake(.fileNoSuchFile) }
        return entry(for: node)
    }

    public func rawEntries(inDirectory url: URL) throws(FileFailure) -> [RawEntry] {
        whileListing()
        if unlistableDirectories.contains(url.path) {
            throw .fake(.fileReadNoPermission)
        }
        let folder = url.path
        return (Array(nodes.values) + twins)
            .filter { Self.folder(of: $0.path) == folder }
            .filter { !isApart($0.path) || Self.folder(of: $0.path).unicodeScalars.elementsEqual(folder.unicodeScalars) }
            .sorted { $0.path < $1.path }
            .map(entry(for:))
    }

    public func rename(_ currentName: String, in folder: URL, to newName: String) throws(FileFailure) {
        let given = folder.path + "/" + currentName
        askedRenameCount += 1
        if let failure = unrenamablePaths[given] { throw failure }
        guard let node = node(at: given) else { throw .fake(.fileNoSuchFile) }
        if let longestWayToAMark, node.path.utf8.count > longestWayToAMark {
            throw FileFailure.fake(.fileWriteUnknown).comingTo(.losesDownloadMark)
        }
        renameCount += 1
        // The kernel compares the names it is given: the same bytes on both
        // sides is no rename at all, and it says so by succeeding.
        if currentName.unicodeScalars.elementsEqual(newName.unicodeScalars) { return }
        // A volume that keeps names its own way takes the two forms of a name for one name: it succeeds, and stores
        // what it stored.
        if ownFormRoot(of: node.path) != nil, currentName == newName { return }
        // And one that takes the item for another to replace: it succeeds, and the item is gone.
        if unsafeRoots.contains(where: { node.path.hasPrefix($0 + "/") }), currentName == newName {
            nodes[node.path] = nil
            return
        }
        let oldPath = node.path
        let newPath = (oldPath as NSString).deletingLastPathComponent + "/" + newName

        // Re-key the entry and every descendant. Descendant paths start with
        // `oldPath` exactly (they were stored that way), so dropping its scalars
        // swaps just the renamed prefix. Only a *directory* can have descendants,
        // so skip the whole-store scan for files — otherwise renaming N flat
        // files is O(N²), which makes scale tests crawl (mirrors the same guard
        // the real use case needs).
        let descendants = node.isDirectory
            ? nodes.values.filter { $0.path.unicodeScalars.starts(with: (oldPath + "/").unicodeScalars) }
            : []

        nodes[oldPath] = nil
        for descendant in descendants { nodes[descendant.path] = nil }

        nodes[newPath] = Node(path: newPath,
                              isDirectory: node.isDirectory,
                              hasHiddenFlag: node.hasHiddenFlag)
        for descendant in descendants {
            let rekeyed = newPath + String(descendant.path.unicodeScalars.dropFirst(oldPath.unicodeScalars.count))
            nodes[rekeyed] = Node(path: rekeyed,
                                  isDirectory: descendant.isDirectory,
                                  hasHiddenFlag: descendant.hasHiddenFlag)
        }
    }

    public func isSameItem(_ one: URL, _ other: URL) -> Bool {
        func found(_ url: URL) -> Node? {
            node(at: url.path) ?? (ignoresCase
                ? nodes.values.first { $0.path.caseInsensitiveCompare(url.path) == .orderedSame } : nil)
        }
        guard let one = found(one), let other = found(other) else { return false }
        return one.path == other.path
    }

    public func isInside(_ place: URL, folder: URL) -> Bool {
        place.path == folder.path || place.path.hasPrefix(folder.path + "/")
    }

    public func endRenames() {
        hasEndedRenames = true
    }
}
