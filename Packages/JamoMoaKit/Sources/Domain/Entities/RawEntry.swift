import Foundation

/// One filesystem entry as it actually exists on disk.
///
/// `rawName` carries the exact Unicode scalars the filesystem hands back — NFD or
/// NFC, untouched. This is the whole point: `URL` and `FileManager` silently
/// decompose names to NFD, so the domain can only reason about normalization if
/// it is handed the raw bytes instead. On most volumes those are the scalars on
/// disk; ``nameKeeping`` says where they aren't.
///
/// The entry carries what the file system says — its name, its kind and its
/// hidden flag — the same facts whichever way it was read (one item, or a
/// folder's listing). What those facts mean, such as whether the entry is
/// hidden, is decided here.
public nonisolated struct RawEntry: Sendable, Equatable {
    public let rawName: String
    public let isDirectory: Bool
    /// The file system's hidden flag (`UF_HIDDEN` — what hides an item in the file manager without renaming it), as
    /// read. Not whether the entry is hidden: that is ``isHidden``.
    public let hasHiddenFlag: Bool
    /// How the entry's volume keeps names. Where the volume decides the form (``NameKeeping/composed``,
    /// ``NameKeeping/decomposed``), a listing reads ``rawName`` decomposed whatever is on disk, and a rename from one
    /// form to the other changes nothing a listing can read back. (An item read on its own can read composed there,
    /// once this Mac has written its name.)
    public let nameKeeping: NameKeeping
    /// A socket, a pipe or a device: it has a name, and no contents a copy or an archive could take.
    public let isSpecialFile: Bool

    public init(rawName: String, isDirectory: Bool, hasHiddenFlag: Bool, nameKeeping: NameKeeping = .asWritten,
                isSpecialFile: Bool = false) {
        self.rawName = rawName
        self.isDirectory = isDirectory
        self.hasHiddenFlag = hasHiddenFlag
        self.nameKeeping = nameKeeping
        self.isSpecialFile = isSpecialFile
    }

    /// The same entry, its volume keeping names another way — what reading the entry's folder found out.
    public func keeping(_ nameKeeping: NameKeeping) -> RawEntry {
        RawEntry(rawName: rawName, isDirectory: isDirectory, hasHiddenFlag: hasHiddenFlag, nameKeeping: nameKeeping,
                 isSpecialFile: isSpecialFile)
    }

    /// Hidden the way the file manager hides it: a name that starts with a dot, or the hidden flag. A hidden entry is
    /// walked into but never listed or renamed (``BuildNormalizationPlanUseCase``) — whether it was handed over itself
    /// or found inside a folder.
    public var isHidden: Bool {
        rawName.hasPrefix(".") || hasHiddenFlag
    }

    /// An app: a *folder* named `*.app` — a plain file that happens to end in ".app" isn't one. Case-insensitive —
    /// LaunchServices treats `.APP`/`.App` as bundles too (the suffix is ASCII, so `lowercased()` has no normalization
    /// pitfalls).
    var isAppBundle: Bool {
        isDirectory && rawName.lowercased().hasSuffix(".app")
    }

    /// Something only a Mac has a use for: how Finder showed a folder (`.DS_Store`), a folder's custom icon (`Icon` and
    /// a carriage return), a file's extended attributes kept beside it (`._` and its name) and the folder an unpacked
    /// archive may have them in (`__MACOSX`). Elsewhere they are clutter.
    var isMacOnly: Bool {
        rawName == ".DS_Store" || rawName == "Icon\r" || rawName.hasPrefix("._")
            || (isDirectory && rawName == "__MACOSX")
    }
}
