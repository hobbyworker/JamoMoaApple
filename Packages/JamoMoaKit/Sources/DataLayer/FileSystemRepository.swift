import Darwin
import Dispatch
import Domain
import Foundation
import os

/// `FileSystemGateway` backed by the POSIX layer.
///
/// It deliberately bypasses `URL`/`FileManager` for everything name-related:
/// both decompose paths to NFD. The attribute calls (`getattrlist`,
/// `getattrlistbulk`) and `rename` all deal in the exact bytes on disk, which is
/// what this whole app is about.
///
/// **One item and a folder's listing read the same facts the same way** — the
/// name, the kind and the hidden flag, through the attribute calls and one
/// decoder (``entry(at:nameKeeping:fallbackPath:)``), and how the volume keeps
/// names (``nameKeeping(volumeType:spellings:)``). What the facts mean (hidden
/// or not) is the Domain's.
public nonisolated struct FileSystemRepository: FileSystemGateway {
    /// The rename that refuses to replace: 0, or -1 with `errno` set — `ENOTSUP` on a volume that has no such rename.
    private let renameExclusively: @Sendable (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32
    /// The volume an item is on, asked through its folder and the item itself.
    private let volume: @Sendable (_ folder: String, _ item: String) -> Volume
    /// Puts back on the item at a path the mark a rename took away.
    private let putBack: @Sendable (_ mark: DownloadMark, _ path: String) throws(FileFailure) -> Void
    /// Asks the volume itself for the item at a path (``reach(_:)``).
    private let reach: @Sendable (_ path: String) -> Reach
    /// The time since the Mac started, in nanoseconds.
    private let uptime: @Sendable () -> UInt64
    /// What ``endRenames()`` waits for.
    private let renames = RenamesUnderWay()
    /// The folders a volume didn't find a moment ago.
    private let unfound = FoldersUnfound()

    public init() {
        self.init(renameExclusively: { renamex_np($0, $1, UInt32(RENAME_EXCL)) })
    }

    /// With another exclusive rename, on another kind of volume — a test's, answering as a volume without such a
    /// rename does, or standing for a kind that wasn't measured — or one that doesn't find what it lists.
    init(renameExclusively: @escaping @Sendable (UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int32,
         volume: @escaping @Sendable (_ folder: String, _ item: String) -> Volume = Volume.init(ofFolder:item:),
         putBack: @escaping @Sendable (_ mark: DownloadMark, _ path: String) throws(FileFailure) -> Void
             = { mark, path throws(FileFailure) in try mark.putBack(at: path) },
         reach: @escaping @Sendable (_ path: String) -> Reach = FileSystemRepository.reach,
         uptime: @escaping @Sendable () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }) {
        self.renameExclusively = renameExclusively
        self.volume = volume
        self.putBack = putBack
        self.reach = reach
        self.uptime = uptime
    }

    /// What a rename goes by on a volume.
    struct Volume: Equatable {
        /// `statfs`'s name for its file system, empty when it can't be read.
        let type: String
        /// The macOS whose module outside the kernel runs the file system (the FSKit mount flag — macOS 14 sets it
        /// too), or `nil` where the kernel does. FAT and exFAT go by one name either way, and no two of them behave
        /// alike: a volume connected the ordinary way is run by the module, one mounted by hand may be the kernel's.
        let fsKitModuleOf: Int?
        /// An SMB share of another Mac's own disk, APFS or Mac OS Extended (``sharesMacDisk(interfaces:formats:folder:mountPoint:)``).
        let isMacDiskShare: Bool

        init(type: String, fsKitModuleOf: Int? = nil, isMacDiskShare: Bool = false) {
            self.type = type
            self.fsKitModuleOf = fsKitModuleOf
            self.isMacDiskShare = isMacDiskShare
        }

        /// The volume `item`, in `folder`, is on.
        init(ofFolder folder: String, item: String) {
            var volume = statfs()
            guard folder.withCString({ statfs($0, &volume) }) == 0 else {
                self.init(type: "")
                return
            }
            let type = FileSystemRepository.typeName(of: volume)
            let isFSKitModule = volume.f_flags_ext & UInt32(MNT_EXT_FSKIT) != 0
            self.init(type: type,
                      fsKitModuleOf: isFSKitModule ? ProcessInfo.processInfo.operatingSystemVersion.majorVersion : nil,
                      isMacDiskShare: type == "smbfs" && Self.sharesMacDisk(folder, item: item, on: volume))
        }

        /// Whether the share a folder is on is another Mac's own disk — `false` where it can't be told.
        ///
        /// The item answers for its volume. The mount point would too, but the app was handed the item, not the share.
        private static func sharesMacDisk(_ folder: String, item: String, on volume: statfs) -> Bool {
            struct Reply {
                var length: UInt32 = 0
                var capabilities = vol_capabilities_attr_t()
            }
            let mountPoint = withUnsafeBytes(of: volume.f_mntonname) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            var attributes = attrlist()
            attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            attributes.volattr = attrgroup_t(ATTR_VOL_INFO) | attrgroup_t(bitPattern: ATTR_VOL_CAPABILITIES)
            var reply = Reply()
            let status = item.withCString {
                getattrlist($0, &attributes, &reply, MemoryLayout<Reply>.size, UInt32(FSOPT_NOFOLLOW))
            }
            guard status == 0 else { return false }
            // In the order the system numbers them: formats, then interfaces. A bit counts where it is valid.
            let has = reply.capabilities.capabilities
            let valid = reply.capabilities.valid
            return sharesMacDisk(interfaces: has.1 & valid.1, formats: has.0 & valid.0,
                                 folder: folder, mountPoint: mountPoint)
        }

        /// What an SMB share says of itself, read as a Mac's own disk or not:
        /// - only a Mac offers to copy a file on its side (`VOL_CAP_INT_COPYFILE`);
        /// - its APFS and Mac OS Extended disks have lasting file numbers (`VOL_CAP_FMT_PERSISTENTOBJECTIDS`), an exFAT
        ///   or a FAT disk it shares doesn't.
        ///
        /// A disk connected *inside* the shared folder goes by the share's answers. That is where a Mac connects
        /// disks when its whole system disk is shared — `Volumes` — so no folder below one of that name counts.
        static func sharesMacDisk(interfaces: UInt32, formats: UInt32, folder: String, mountPoint: String) -> Bool {
            guard interfaces & UInt32(VOL_CAP_INT_COPYFILE) != 0,
                  formats & UInt32(VOL_CAP_FMT_PERSISTENTOBJECTIDS) != 0 else { return false }
            let below = folder.hasPrefix(mountPoint) ? folder.dropFirst(mountPoint.count) : Substring(folder)
            return !below.split(separator: "/").contains("Volumes")
        }
    }

    /// What renaming an item to its own name's other spelling comes to, where both spellings find the item.
    enum OwnSpelling: Equatable {
        /// The item stays, and the rename is worth asking for: measured.
        case keepsItem
        /// Every name reaches the volume composed, whatever spelling it is asked under, so an item that is found counts
        /// as having the composed name. Nothing is asked of the volume.
        case needsNoRename
        /// Not known to leave the item there. A rename to a name that finds nothing is an ordinary one.
        case mayLoseItem
    }

    /// Where a rename to the name's own other spelling is safe. It isn't everywhere: a file system may take the
    /// destination for an item to replace and remove it — and it was the item itself. The FAT and exFAT modules of
    /// macOS 14 do, and answer success; so does a server's folder mounted with rclone over FUSE, with an error or
    /// without one. The file is gone from the volume. So the rename is asked for only where items were seen to stay —
    /// files with and without contents, folders with and without, made a moment ago and found after the volume was
    /// connected again.
    /// - APFS, Mac OS Extended, UDF: items stay (macOS 14 and 27).
    /// - FAT and exFAT run by the kernel, or by macOS 14's modules, find a name only when it is stored composed:
    ///   nothing to rename. Under macOS 27's modules items stay, and exFAT's finds a name under either spelling
    ///   whichever is stored: there the rename is what stores it composed. The modules in between weren't measured,
    ///   and nothing is asked of them: names this Mac stored are composed, and one another device stored decomposed
    ///   — if they find it — stays so.
    /// - An SMB share is asked for every name composed: the rename would name one name twice. A server that takes the
    ///   two spellings for one name finds an item stored decomposed too. Another Mac's own disk is one: there items
    ///   stay, and the rename stores the name composed. What another server does with it depends on what is behind
    ///   it, and nothing is asked.
    /// - Anything else: what is behind the volume decides — an NFS server, the program behind a FUSE or a WebDAV
    ///   volume — and its type doesn't say what that is.
    static func ownSpelling(on volume: Volume) -> OwnSpelling {
        switch (volume.type, volume.fsKitModuleOf) {
        case ("apfs", _), ("hfs", _), ("udf", _): .keepsItem
        case ("exfat", let macOS?) where macOS >= 27,
             ("msdos", let macOS?) where macOS >= 27: .keepsItem
        case ("smbfs", _) where volume.isMacDiskShare: .keepsItem
        case ("exfat", _), ("msdos", _), ("smbfs", _): .needsNoRename
        default: .mayLoseItem
        }
    }

    /// How a volume of this type — `statfs`'s name for its file system — keeps names (``RawEntry/nameKeeping``),
    /// where the type alone says it.
    /// - FAT, exFAT and UDF volumes and SMB shares: macOS hands a name to them composed whatever form it is given,
    ///   and hands every name back decomposed.
    /// - A Mac OS Extended volume stores every name decomposed.
    /// - APFS stores a name as it is written. So may the rest; what the names there show is
    ///   ``nameKeeping(volumeType:spellings:)``'s to add.
    ///
    /// Where the volume decides the form, the two spellings of a name are one name.
    static func nameKeeping(volumeType: String) -> NameKeeping {
        switch volumeType {
        case "exfat", "msdos", "udf", "smbfs": .composed
        case "hfs":                            .decomposed
        default:                               .asWritten
        }
    }

    /// What looking a name up under its other spelling told (``spellings(of:listing:lookUp:)``).
    enum Spellings: Equatable {
        /// The other spelling is no name there, or another item's: the two are two names.
        case apart
        /// Both spellings find the same item.
        case one
        /// No name with two spellings could be looked at.
        case untold
        /// No name has two spellings: there is nothing to tell, and nothing to convert.
        case none
    }

    /// How a volume keeps names, from its type and — where the type leaves it open — from how the names in one of
    /// its folders are looked up.
    /// - On APFS the two spellings of a name are one name; nothing is looked up.
    /// - Any other kind that leaves it open has something behind it that decides: the server of an NFS share, the
    ///   program behind a FUSE or a WebDAV volume. Where the two spellings are two names
    ///   (``NameKeeping/spellingsApart``) — an NFS share as macOS connects one by default — a rename is an ordinary
    ///   one. Where they find one item, a rename from one to the other may lose it (``OwnSpelling/mayLoseItem``),
    ///   and names are left as they are (``NameKeeping/unsafeToRename``). So are names nothing could be told of.
    static func nameKeeping(volumeType: String, spellings: () -> Spellings) -> NameKeeping {
        let declared = nameKeeping(volumeType: volumeType)
        guard declared == .asWritten, volumeType != "apfs" else { return declared }
        return switch spellings() {
        case .apart:        .spellingsApart
        case .one, .untold: .unsafeToRename
        case .none:         .asWritten
        }
    }

    /// Whether the two spellings of a name are two names in a folder, told from names it holds: the first of `names`
    /// that has two spellings and is found under its own. `lookUp` gives an item's identity under a name, or `nil`
    /// with `errno` set; `listing` gives the names the folder holds, or `nil` where it can't be listed. A few names
    /// are tried, then it is left untold.
    ///
    /// Another identity under the other spelling is another item only when the folder lists that spelling too: some
    /// volumes give one item another number under each spelling it is asked by.
    static func spellings(of names: some Sequence<String>, listing: () -> [String]?,
                          lookUp: (String) -> FileIdentity?) -> Spellings {
        var result = Spellings.none
        var tried = 0
        for name in names {
            let composed = NameForm.composed(name)
            let decomposed = NameForm.decomposed(name)
            guard !composed.unicodeScalars.elementsEqual(decomposed.unicodeScalars) else { continue }
            if result == .none { result = .untold }
            // A name that isn't found under its own spelling tells nothing: something between changes the names.
            if let own = lookUp(name) {
                let other = name.unicodeScalars.elementsEqual(composed.unicodeScalars) ? decomposed : composed
                if let twin = lookUp(other) {
                    if twin == own { return .one }
                    if let listed = listing() {
                        guard listed.contains(where: { $0.unicodeScalars.elementsEqual(other.unicodeScalars) })
                        else { return .one }
                        // Two items, one for each spelling. Another name says whether that is all there is to it.
                        result = .apart
                    }
                } else if errno == ENOENT {
                    return .apart
                }
            }
            tried += 1
            if tried == Self.namesLookedUp { break }
        }
        return result
    }

    /// An item's identity on its volume.
    struct FileIdentity: Equatable {
        let device: dev_t
        let file: ino_t
    }

    /// How many names with two spellings ``spellings(of:listing:lookUp:)`` looks at before leaving it untold.
    private static let namesLookedUp = 4

    /// One item the app has direct access to — a dropped or opened file or
    /// folder. `getattrlist`, not the parent's listing: under the sandbox a
    /// dropped *file*'s folder isn't readable, the item itself is.
    ///
    /// NOFOLLOW (`FSOPT_NOFOLLOW`) keeps a symlink's *own* identity: its own
    /// name is classified and `rename` operates on the link itself. Following
    /// here would classify the *target's* name but still rename the link —
    /// destroying the user's link under a foreign name. A symlink is never a
    /// directory, so link cycles can't be walked into either.
    public func rawEntry(at url: URL) throws(FileFailure) -> RawEntry {
        let path = SystemPath.reaching(url.path)
        var attributes = Self.attributes(listing: false)
        var buffer = [UInt8](repeating: 0, count: Self.oneEntryCapacity)
        let status = buffer.withUnsafeMutableBytes { raw in
            getattrlist(path, &attributes, raw.baseAddress, raw.count, UInt32(FSOPT_NOFOLLOW))
        }
        guard status == 0 else { throw FileFailure(posixCode: errno) }
        // An item's name is kept where its folder is. `statfs` follows a link, so a link is asked through its folder —
        // and when that can't be read (under the sandbox a dropped file's folder may not be), through the item.
        var volume = statfs()
        let folder = SystemPath.reaching(url.deletingLastPathComponent().path, room: Int(NAME_MAX))
        let known = folder.withCString { statfs($0, &volume) } == 0 || path.withCString { statfs($0, &volume) } == 0
        let entry = buffer.withUnsafeBytes { raw in
            Self.entry(at: raw.baseAddress!, nameKeeping: .asWritten, fallbackPath: { _ in path })
        }
        // A volume whose kind can't be read is of a kind that leaves it open.
        let keeping = Self.nameKeeping(volumeType: known ? Self.typeName(of: volume) : "") {
            Self.spellings(of: [entry.rawName], listing: { Self.names(in: folder) }) { name in
                var info = stat()
                guard (folder + "/" + name).withCString({ lstat($0, &info) }) == 0 else { return nil }
                return FileIdentity(device: info.st_dev, file: info.st_ino)
            }
        }
        return keeping == .asWritten ? entry : entry.keeping(keeping)
    }

    /// A folder's immediate children, hidden ones included (`.DS_Store`), in the
    /// order the file system gives them. `getattrlistbulk` reads each child's
    /// name, kind and flags in the same pass — a symlink as itself, never its
    /// target — so a listing costs a call per batch, not a call per child.
    public func rawEntries(inDirectory url: URL) throws(FileFailure) -> [RawEntry] {
        let folder = SystemPath.reaching(url.path)
        let directory = folder.withCString { open($0, O_RDONLY | O_DIRECTORY | O_CLOEXEC) }
        guard directory >= 0 else { throw FileFailure(posixCode: errno) }
        defer { close(directory) }
        var volume = statfs()
        // A volume whose kind can't be read is of a kind that leaves it open.
        let volumeType = fstatfs(directory, &volume) == 0 ? Self.typeName(of: volume) : ""
        // What the type says; what the names say comes after they are read.
        let keeping = Self.nameKeeping(volumeType: volumeType)

        var attributes = Self.attributes(listing: true)
        var buffer = [UInt8](repeating: 0, count: Self.batchCapacity)
        var entries: [RawEntry] = []
        while true {
            let count = buffer.withUnsafeMutableBytes { raw in
                getattrlistbulk(directory, &attributes, raw.baseAddress, raw.count, 0)
            }
            guard count >= 0 else { throw FileFailure(posixCode: errno) }
            if count == 0 { break }
            buffer.withUnsafeBytes { raw in
                var cursor = raw.baseAddress!
                for _ in 0..<count {
                    let length = cursor.loadUnaligned(as: UInt32.self)
                    entries.append(Self.entry(at: cursor, nameKeeping: keeping,
                                              fallbackPath: { SystemPath.reaching(folder + "/" + $0) }))
                    cursor = cursor.advanced(by: Int(length))
                }
            }
        }
        guard keeping == .asWritten else { return entries }
        let told = Self.nameKeeping(volumeType: volumeType) {
            Self.spellings(of: entries.lazy.map(\.rawName), listing: { entries.map(\.rawName) }) { name in
                var info = stat()
                guard name.withCString({ fstatat(directory, $0, &info, AT_SYMLINK_NOFOLLOW) }) == 0 else { return nil }
                return FileIdentity(device: info.st_dev, file: info.st_ino)
            }
        }
        return told == .asWritten ? entries : entries.map { $0.keeping(told) }
    }

    public func rename(_ currentName: String, in folder: URL, to newName: String) throws(FileFailure) {
        // The folder's path is used as it was handed over. Where the two spellings of
        // a name are one name the file system finds the folder under either; where
        // they are two, the plan builds every place below a root from the exact
        // names (`URL.entry(named:isDirectory:)`). The two leaves are the exact
        // names, never a `URL`'s: the kernel compares the names it is given, and
        // when both are the same bytes it returns success without renaming anything.
        // A folder too deep for its path is reached by its composed one, where that is the same folder (``SystemPath``).
        let folderPath = SystemPath.reaching(folder.path, room: 1 + max(currentName.utf8.count, newName.utf8.count))
        let oldPath = folderPath + "/" + currentName
        let newPath = folderPath + "/" + newName

        // `withCString` encodes the String's scalars as UTF-8 verbatim, so the
        // bytes in both names reach the filesystem untouched.
        //
        // RENAME_EXCL refuses to clobber an existing *other* file at the
        // destination. On APFS this never fires for a normalization rename —
        // the NFC twin resolves to the source entry itself — but on a volume
        // that keeps an NFD and an NFC name as two files, plain `rename` would
        // silently destroy the NFC one.
        //
        // Two answers mean the exclusive rename can't tell: "not supported" (FAT, exFAT, network volumes), and — on a
        // volume where the two spellings are one name, and the exclusive rename counts the item's own other spelling
        // as taken (Mac OS Extended, UDF) — "exists". Then the destination is looked at instead.
        //
        // Where the item might be lost over its own other spelling, the destination is looked at before anything is
        // asked of the volume: whatever is found there — the item itself, or another — ends it.
        let volume = volume(folderPath, oldPath)
        let ownSpelling = Self.ownSpelling(on: volume)
        do throws(FileFailure) {
            // `String ==` is canonical equivalence: one name, whichever its spelling.
            if ownSpelling == .needsNoRename, currentName == newName {
                try find(oldPath)
                return
            }
            try renames.during { () throws(FileFailure) in
                let mark = DownloadMark(of: oldPath)
                // Undoing the rename afterwards wouldn't bring the mark back.
                if let mark, !mark.canBePutBack {
                    throw FileFailure(posixCode: ENAMETOOLONG).comingTo(.losesDownloadMark)
                }
                try move(currentName, to: newName, in: folderPath, ownSpelling: ownSpelling)
                guard let mark else { return }
                do throws(FileFailure) {
                    try putBack(mark, newPath)
                } catch {
                    // A download without its mark is one macOS wouldn't check. What failed leaves the item as it was:
                    // the old name, and the mark on it.
                    try? move(newName, to: currentName, in: folderPath, ownSpelling: ownSpelling)
                    try? putBack(mark, oldPath)
                    throw error.comingTo(.losesDownloadMark)
                }
            }
        } catch where error.cause == .notFound && Self.isOutOfReach(currentName, in: folderPath, on: volume) {
            throw error.comingTo(.nameOutOfReach)
        }
    }

    /// Whether an item that wasn't found is one this Mac can't reach, rather than one that is gone: its folder lists
    /// the name, in a spelling that isn't the composed one, on a volume that is asked for every name composed
    /// (``nameKeeping(volumeType:)``). Another device stored the name decomposed; nothing asked for here finds it.
    private static func isOutOfReach(_ name: String, in folderPath: String, on volume: Volume) -> Bool {
        // Scalars, not `==`: `String` equality would call the two spellings the same.
        nameKeeping(volumeType: volume.type) == .composed
            && !name.unicodeScalars.elementsEqual(NameForm.composed(name).unicodeScalars)
            && names(in: folderPath)?.contains { $0.unicodeScalars.elementsEqual(name.unicodeScalars) } ?? false
    }

    public func endRenames() {
        renames.end()
    }

    public func isSameItem(_ one: URL, _ other: URL) -> Bool {
        var first = stat(), second = stat()
        return lstat(SystemPath.reaching(one.path), &first) == 0 && lstat(SystemPath.reaching(other.path), &second) == 0
            && first.st_dev == second.st_dev && first.st_ino == second.st_ino
    }

    public func isInside(_ place: URL, folder: URL) -> Bool {
        var sought = stat(), found = stat()
        guard stat(SystemPath.reaching(folder.path), &sought) == 0 else { return false }
        // Without the links in it, each folder a path goes through is one the place is in.
        let given = SystemPath.reaching(place.path)
        var path = given
        if let resolved = realpath(given, nil) {
            path = String(cString: resolved)
            free(resolved)
        }
        while true {
            if lstat(path.isEmpty ? "/" : path, &found) == 0,
               found.st_dev == sought.st_dev, found.st_ino == sought.st_ino { return true }
            if path.isEmpty { return false }
            path = path.folderAndName.folder
        }
    }

    /// Finds an item on a volume that is asked for every name composed (``OwnSpelling/needsNoRename``): found, its
    /// name is stored composed and there is nothing to rename.
    private func find(_ path: String) throws(FileFailure) {
        let now = uptime()
        let answer = unfound.holds(path, at: now) ? Reach.notFound(isFolder: true) : reach(path)
        switch answer {
        case .found:
            return
        case .unreadable(let code):
            throw FileFailure(posixCode: code)
        case .notFound(let isFolder):
            if isFolder { unfound.add(path, at: now) }
            throw FileFailure(posixCode: ENOENT)
        }
    }

    /// What asking a volume for an item came to.
    enum Reach: Equatable {
        case found
        /// The volume doesn't find it. A folder's answer is one to keep (``reach(_:)``).
        case notFound(isFolder: Bool)
        /// It couldn't be looked at — with the `errno`.
        case unreadable(Int32)
    }

    /// Asks the volume itself for the item at a path. `lstat` alone doesn't: for half a minute after a folder was
    /// listed, an SMB share answers it from the listing — for a name the server keeps decomposed too, which nothing
    /// the share is asked for finds.
    /// - Anything but a folder is opened, and the server is asked every time.
    /// - A folder isn't opened on the server until something in it is asked for, so it is asked for through itself
    ///   (`/.`). That tells the first time; for the next seconds the share answers that the folder is there. So a
    ///   folder that wasn't found is asked for again only after a while (``FoldersUnfound``).
    static func reach(_ path: String) -> Reach {
        var info = stat()
        guard path.withCString({ lstat($0, &info) }) == 0 else {
            return errno == ENOENT ? .notFound(isFolder: false) : .unreadable(errno)
        }
        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        if isFolder {
            // A folder that is there and closed answers with another code: found.
            guard (path + "/.").withCString({ lstat($0, &info) }) != 0, errno == ENOENT else { return .found }
        } else {
            // The link itself, and never a wait for a pipe's other end. What is there and can't be opened is found.
            let opened = path.withCString { open($0, O_RDONLY | O_SYMLINK | O_NONBLOCK | O_CLOEXEC) }
            if opened >= 0 { close(opened) }
            guard opened < 0, errno == ENOENT else { return .found }
        }
        return .notFound(isFolder: isFolder)
    }

    /// The rename itself, and nothing that goes with it.
    private func move(_ currentName: String, to newName: String, in folderPath: String,
                      ownSpelling: OwnSpelling) throws(FileFailure) {
        let outcome = (folderPath + "/" + currentName).withCString { old in
            (folderPath + "/" + newName).withCString { new -> Outcome in
                let look = { Self.destination(new, of: old, names: [currentName, newName], in: folderPath,
                                              ownSpelling: ownSpelling) }
                if ownSpelling == .mayLoseItem, let refusal = look().refusal { return refusal }
                if renameExclusively(old, new) == 0 { return .renamed }
                let answer = errno
                guard answer == ENOTSUP || answer == EEXIST else { return .failed(answer) }
                let found = look()
                if let refusal = found.refusal { return refusal }
                // "Exists", and nothing is found there: the volume sees something this can't.
                if answer == EEXIST, found == .nothing { return .failed(answer) }
                return Darwin.rename(old, new) == 0 ? .renamed : .failed(errno)
            }
        }
        switch outcome {
        case .renamed:          return
        case .failed(let code): throw FileFailure(posixCode: code)
        case .leftAlone:        throw FileFailure(posixCode: ENOTSUP).comingTo(.mayLoseItem)
        }
    }

    /// How a rename ended.
    private enum Outcome {
        case renamed
        /// The volume, or the look before it, said no — with the `errno`.
        case failed(Int32)
        /// Not asked for: the volume might have lost the item (``OwnSpelling/mayLoseItem``).
        case leftAlone
    }

    /// What the new name finds before a rename.
    private enum Destination: Equatable {
        case nothing
        /// The item itself, under its other spelling, on a volume known to leave it there.
        case itself
        /// The item itself, on a volume that might lose it.
        case itselfAtRisk
        case another
        /// It couldn't be looked at — with the `errno`.
        case unreadable(Int32)

        /// Why the rename isn't asked for, or `nil` where it may be. Another item there is `EEXIST`, as the exclusive
        /// rename would say.
        var refusal: Outcome? {
            switch self {
            case .nothing, .itself:     nil
            case .itselfAtRisk:         .leftAlone
            case .another:              .failed(EEXIST)
            case .unreadable(let code): .failed(code)
            }
        }
    }

    /// Looks at what the new name of the item at `old` finds (``rename(_:in:to:)``): the item itself when it is of
    /// one identity and one entry of the folder — or, where a volume may give one item two identities, one entry.
    ///
    /// The look and the rename are two calls: an item another program creates under that name between them is
    /// replaced. Nothing narrower exists without the volume's help.
    private static func destination(_ new: UnsafePointer<CChar>, of old: UnsafePointer<CChar>, names: [String],
                                    in folder: String, ownSpelling: OwnSpelling) -> Destination {
        var source = stat()
        guard lstat(old, &source) == 0 else { return .unreadable(errno) }
        var found = stat()
        guard lstat(new, &found) == 0 else { return errno == ENOENT ? .nothing : .unreadable(errno) }
        let isOneIdentity = found.st_dev == source.st_dev && found.st_ino == source.st_ino
        let entries = entries(of: names, in: folder)
        if let entries, entries > 1 { return .another }
        if ownSpelling == .keepsItem { return isOneIdentity ? .itself : .another }
        // `String ==`: one name in its two spellings, and the folder has it once.
        return isOneIdentity || (entries != nil && names.allSatisfy { $0 == names[0] }) ? .itselfAtRisk : .another
    }

    /// How many entries of the folder have one of the two names: two that share an identity, as two links to one file
    /// do, or two files on a volume whose identities repeat, are still two. `nil` where the folder can't be listed —
    /// under the sandbox a dropped file's may not be — which leaves the identity as the answer.
    ///
    /// Two spellings of one name, on a volume where the spellings are one name (``nameKeeping(volumeType:)``), are
    /// one entry and there is nothing to count.
    private static func entries(of names: [String], in folder: String) -> Int? {
        var volume = statfs()
        // `String ==` is canonical equivalence: the same name, whichever its spelling.
        if names.allSatisfy({ $0 == names[0] }), folder.withCString({ statfs($0, &volume) }) == 0,
           nameKeeping(volumeType: typeName(of: volume)) != .asWritten {
            return 1
        }
        // Scalars, not `==`: `String` equality would call the two spellings the same.
        return Self.names(in: folder)?.count { name in
            names.contains { $0.unicodeScalars.elementsEqual(name.unicodeScalars) }
        }
    }

    /// The names a folder holds, exactly as it lists them — `nil` when it can't be listed.
    private static func names(in folder: String) -> [String]? {
        guard let listing = folder.withCString({ opendir($0) }) else { return nil }
        defer { closedir(listing) }
        var names: [String] = []
        while let entry = readdir(listing) {
            names.append(withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            })
        }
        return names
    }

    /// `statfs`'s name for the volume's file system — `apfs`, `hfs`, `exfat`, `msdos`, `udf`, `smbfs`, `nfs`.
    static func typeName(of volume: statfs) -> String {
        withUnsafeBytes(of: volume.f_fstypename) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    // MARK: - Attribute helpers

    /// What both calls ask for: the name (its exact bytes, NFD or NFC), the
    /// object's kind and its flags — and which of them came back. A listing also
    /// asks for each child's own error, so one unreadable child doesn't end the
    /// listing.
    private static func attributes(listing: Bool) -> attrlist {
        var attributes = attrlist()
        attributes.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        var common = UInt32(ATTR_CMN_RETURNED_ATTRS) | UInt32(ATTR_CMN_NAME) | UInt32(ATTR_CMN_OBJTYPE)
            | UInt32(ATTR_CMN_FLAGS)
        if listing { common |= UInt32(ATTR_CMN_ERROR) }
        attributes.commonattr = attrgroup_t(common)
        return attributes
    }

    /// Room for one entry: the fixed part and a name of up to 255 UTF-16 units,
    /// three UTF-8 bytes each at most — with plenty to spare.
    private static let oneEntryCapacity = 4096
    /// Room for a batch of a listing — some hundreds of entries per call.
    private static let batchCapacity = 256 * 1024

    /// One entry as the attribute calls lay it out: its length, the set of
    /// attributes returned, then each returned attribute in the order of its
    /// bit — the child's error (listings only), the name's reference, the kind,
    /// the flags — with the name's bytes after. `nameKeeping` is the entry's
    /// volume's, read apart and carried into the entry.
    ///
    /// A file system may not return the kind or the flags (or a child's error
    /// leaves them out); then they are read with `lstat` — NOFOLLOW like the
    /// rest — at `fallbackPath(name)`, so every path still hands over the same
    /// facts. NFS, SMB and FUSE volumes are exactly where NFD-polluted names live.
    private static func entry(at start: UnsafeRawPointer, nameKeeping: NameKeeping,
                              fallbackPath: (String) -> String) -> RawEntry {
        var field = start.advanced(by: MemoryLayout<UInt32>.size)
        let returned = field.loadUnaligned(as: attribute_set_t.self).commonattr
        field = field.advanced(by: MemoryLayout<attribute_set_t>.size)
        if returned & attrgroup_t(ATTR_CMN_ERROR) != 0 {
            field = field.advanced(by: MemoryLayout<UInt32>.size)
        }
        var name = ""
        if returned & attrgroup_t(ATTR_CMN_NAME) != 0 {
            let reference = field.loadUnaligned(as: attrreference_t.self)
            name = String(cString: field.advanced(by: Int(reference.attr_dataoffset))
                .assumingMemoryBound(to: CChar.self))
            field = field.advanced(by: MemoryLayout<attrreference_t>.size)
        }
        var isDirectory: Bool?
        var isSpecialFile: Bool?
        if returned & attrgroup_t(ATTR_CMN_OBJTYPE) != 0 {
            let kind = field.loadUnaligned(as: fsobj_type_t.self)
            isDirectory = kind == fsobj_type_t(VDIR.rawValue)
            isSpecialFile = [VSOCK, VFIFO, VBLK, VCHR].contains { kind == fsobj_type_t($0.rawValue) }
            field = field.advanced(by: MemoryLayout<fsobj_type_t>.size)
        }
        var flags: UInt32?
        if returned & attrgroup_t(ATTR_CMN_FLAGS) != 0 {
            flags = field.loadUnaligned(as: UInt32.self)
        }

        if isDirectory == nil || flags == nil {
            var info = stat()
            if fallbackPath(name).withCString({ lstat($0, &info) }) == 0 {
                isDirectory = isDirectory ?? ((info.st_mode & S_IFMT) == S_IFDIR)
                isSpecialFile = isSpecialFile ?? [S_IFSOCK, S_IFIFO, S_IFBLK, S_IFCHR].contains(info.st_mode & S_IFMT)
                flags = flags ?? info.st_flags
            }
        }
        return RawEntry(rawName: name,
                        isDirectory: isDirectory ?? false,
                        hasHiddenFlag: (flags ?? 0) & UInt32(UF_HIDDEN) != 0,
                        nameKeeping: nameKeeping,
                        isSpecialFile: isSpecialFile ?? false)
    }
}

/// The renames under way, and whether another may begin. A rename can be two steps — the name, then the mark macOS took
/// away with it — and a quit between them would leave the item without the mark.
private nonisolated final class RenamesUnderWay: Sendable {
    /// How long a rename may hold up a quit: a server that doesn't answer must not hold it for good.
    private static let patience = DispatchTimeInterval.seconds(5)

    private let hasEnded = OSAllocatedUnfairLock(initialState: false)
    private let underWay = DispatchGroup()

    func during(_ rename: () throws(FileFailure) -> Void) throws(FileFailure) {
        let begins = hasEnded.withLock { hasEnded in
            if !hasEnded { underWay.enter() }
            return !hasEnded
        }
        // The app is quitting: there is nobody left to tell.
        guard begins else { throw FileFailure(posixCode: ECANCELED) }
        defer { underWay.leave() }
        try rename()
    }

    func end() {
        hasEnded.withLock { $0 = true }
        _ = underWay.wait(timeout: .now() + Self.patience)
    }
}

/// The folders a volume didn't find, kept while asking again wouldn't tell (``FileSystemRepository/reach(_:)``).
private nonisolated final class FoldersUnfound: Sendable {
    /// Longer than a share was seen to go on answering that such a folder is there: under four seconds.
    private static let span: UInt64 = 10 * NSEC_PER_SEC

    private let askedAt = OSAllocatedUnfairLock(initialState: [String: UInt64]())

    /// Whether the folder at a path was asked for within the span, and not found.
    func holds(_ path: String, at now: UInt64) -> Bool {
        askedAt.withLock { askedAt in
            askedAt = askedAt.filter { now >= $0.value && now - $0.value < Self.span }
            return askedAt[path] != nil
        }
    }

    /// Counted from when the volume was asked: an answer that was kept isn't asked for, and doesn't start the span again.
    func add(_ path: String, at now: UInt64) {
        askedAt.withLock { askedAt in
            if askedAt[path] == nil { askedAt[path] = now }
        }
    }
}
