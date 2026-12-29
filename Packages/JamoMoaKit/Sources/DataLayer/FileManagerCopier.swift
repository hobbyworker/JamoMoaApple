import Darwin
import Domain
import Foundation

/// ``FileCopying`` through `FileManager`. It writes the destination's name in NFD — see ``CopyIntoFolderUseCase``
/// for why that is left alone.
///
/// The copy is made in its place, under its own name. One that fails halfway, or that a quit cuts short, is taken away.
public nonisolated struct FileManagerCopier: FileCopying {
    private let copies = UnfinishedItems()

    public init() {}

    @discardableResult
    public func copyItem(at source: URL, to destination: URL) throws(FileFailure) -> Int {
        // Not a copy of this one's making: nothing of it is taken away.
        guard !UnfinishedItems.exists(destination) else { throw FileFailure(posixCode: EEXIST) }
        guard copies.begin(destination) else { throw FileFailure(posixCode: ECANCELED) }
        defer { copies.finish(destination) }
        let copy = CopyUnderWay(copies)
        if let failure = copy.run(from: source, to: destination) {
            // The place itself was taken in the meantime: that is somebody else's.
            if !(failure.cause == .nameIsTaken && copy.made.count <= 1) {
                UnfinishedItems.remove(destination, made: copy.made)
            }
            throw failure
        }
        return copy.passedOver
    }

    public func abandonCopies() {
        copies.end()
    }

    /// What of an item a copy failed over.
    enum Part {
        case file
        /// An extended attribute or a resource fork the item comes with.
        case attribute
        /// A symbolic link, which is all there is of the item.
        case link
    }

    /// An item's failure. A volume that won't take something the item comes with says so in codes of its own —
    /// "invalid argument" for a resource fork on an exFAT disk or a server without named streams — and one that knows
    /// no links that it isn't supported. Each is one cause, unless the code tells another the app knows: no space, no
    /// access.
    static func failure(_ code: Int32, over part: Part) -> FileFailure {
        let failure = FileFailure(posixCode: code)
        guard failure.cause == nil else { return failure }
        return switch part {
        case .file:      failure
        case .attribute: failure.comingTo(.losesForkOrAttribute)
        case .link:      failure.comingTo(.losesLink)
        }
    }
}

/// One item being copied. `FileManager` goes through a folder and makes the folders in it; the files and the links go
/// through `copyfile`. That can be stopped in the middle of a file, where `FileManager` writes a large one to its end —
/// and a network volume doesn't let go of a file that is still being written, nor of the folder it is in. And it tells
/// when a volume can't store a link (WebDAV), which `FileManager` leaves out without a word.
private nonisolated final class CopyUnderWay: NSObject, FileManagerDelegate {
    private let copies: UnfinishedItems
    /// What was begun with, a folder before what is in it — the paths, as the system takes them.
    private var begun: [(source: String, copy: String)] = []
    /// Why a file couldn't be copied; nothing more is copied then.
    private var failureCode: Int32?
    /// What of it that was over.
    private var failedOver = FileManagerCopier.Part.file
    /// How many sockets, pipes and devices in the folder were passed over.
    private(set) var passedOver = 0
    /// Whether `copyfile` tells, on the volume copied to, that what it wrote couldn't be stored.
    private var isToldOfLosses = true
    /// The length of the file being copied.
    private var length: off_t = 0

    init(_ copies: UnfinishedItems) {
        self.copies = copies
    }

    /// What there is of the copy, or may be: the item itself first.
    var made: [String] { begun.map(\.copy) }

    /// Copies the item. Returns why it isn't whole, if it isn't.
    func run(from source: URL, to destination: URL) -> FileFailure? {
        isToldOfLosses = WrittenFile.isCopyfileToldOfLosses(inFolderOf: destination)
        let manager = FileManager()
        manager.delegate = self
        do {
            // By the paths: the delegate is then told each name in a folder as it is, where a URL tells it in NFD.
            try manager.copyItem(atPath: Self.path(of: source), toPath: Self.path(of: destination))
        } catch CocoaError.fileWriteFileExists {
            return FileFailure(posixCode: EEXIST)
        } catch {
            return FileFailure(systemError: error)
        }
        if let failureCode { return FileManagerCopier.failure(failureCode, over: failedOver) }
        if copies.hasEnded { return FileFailure(posixCode: ECANCELED) }
        putDatesBack()
        return nil
    }

    func fileManager(_ fileManager: FileManager, shouldCopyItemAtPath source: String, toPath copy: String) -> Bool {
        guard failureCode == nil, !copies.hasEnded else { return false }
        switch Self.status(of: source).map({ $0.st_mode & S_IFMT }) {
        case S_IFSOCK, S_IFIFO, S_IFCHR, S_IFBLK:
            // Nothing in it to copy. In a folder it is passed over, as it is in an archive, and counted.
            if begun.isEmpty { failureCode = ENOTSUP } else { passedOver += 1 }
            return false
        case S_IFREG, S_IFLNK:
            begun.append((source, copy))
            failureCode = copyFile(source, to: copy)
            return false
        default:
            begun.append((source, copy))
            return true
        }
    }

    /// Copies one file, or a link itself, with everything it has, as `FileManager` does. Returns the failed call's
    /// `errno`.
    private func copyFile(_ source: String, to destination: String) -> Int32? {
        guard let state = copyfile_state_alloc() else { return ENOMEM }
        defer { copyfile_state_free(state) }
        let info = Self.status(of: source)
        length = info?.st_size ?? 0
        failedOver = info.map { $0.st_mode & S_IFMT } == S_IFLNK ? .link : .file
        let answer: copyfile_callback_t = { what, stage, state, _, _, context in
            let code = errno
            guard let state, let context else { return COPYFILE_QUIT }
            let copy = Unmanaged<CopyUnderWay>.fromOpaque(context).takeUnretainedValue()
            if stage == COPYFILE_ERR {
                // Going on would try the same write again, for ever. Stopped here, the call itself may say no more than
                // that it was stopped.
                if code != 0 { copy.failureCode = code }
                if what == COPYFILE_COPY_XATTR { copy.failedOver = .attribute }
                return COPYFILE_QUIT
            }
            if what == COPYFILE_COPY_DATA, stage == COPYFILE_PROGRESS, let loss = copy.loss(in: state) {
                copy.failureCode = loss
                return COPYFILE_QUIT
            }
            return copy.copies.hasEnded ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(answer, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque())
        let status = copyfile(source, destination, state, copyfile_flags_t(COPYFILE_CLONE | COPYFILE_ACL))
        return status == 0 ? nil : failureCode ?? errno
    }

    /// Asks, before `copyfile` closes a file it has written to its end, whether all of it is stored — where the call
    /// itself wouldn't tell. Returns the `errno` when it isn't.
    private func loss(in state: copyfile_state_t) -> Int32? {
        guard !isToldOfLosses else { return nil }
        var copied: off_t = 0
        copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
        guard copied >= length else { return nil }
        var descriptor: Int32 = -1
        copyfile_state_get(state, UInt32(COPYFILE_STATE_DST_FD), &descriptor)
        return WrittenFile.store(descriptor)
    }

    /// Gives the copies the dates of what they are copies of, where they didn't keep them: macOS 14 puts the moment of the
    /// copy in their place on an exFAT disk. What is in a folder comes before the folder, whose own date it changes. A
    /// volume that keeps no date of creation keeps what `copyfile` could give it.
    private func putDatesBack() {
        for (source, copy) in begun.reversed() {
            guard let original = Self.status(of: source), let copied = Self.status(of: copy),
                  copied.st_birthtimespec.tv_sec != 0,
                  Self.isApart(original.st_mtimespec, copied.st_mtimespec)
                      || Self.isApart(original.st_birthtimespec, copied.st_birthtimespec) else { continue }
            var wanted = attrlist()
            wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
            wanted.commonattr = attrgroup_t(ATTR_CMN_CRTIME) | attrgroup_t(ATTR_CMN_MODTIME)
            var dates = (original.st_birthtimespec, original.st_mtimespec)
            _ = setattrlist(copy, &wanted, &dates, MemoryLayout.size(ofValue: dates), UInt32(FSOPT_NOFOLLOW))
        }
    }

    /// Whether two dates differ by more than a volume rounds them — to two seconds on FAT.
    private static func isApart(_ one: timespec, _ other: timespec) -> Bool {
        abs(one.tv_sec - other.tv_sec) > 2
    }

    /// The path as Foundation hands it to the system, in NFD.
    private static func path(of url: URL) -> String {
        url.withUnsafeFileSystemRepresentation { path in path.map { String(cString: $0) } } ?? url.path
    }

    private static func status(of path: String) -> stat? {
        var info = stat()
        return lstat(path, &info) == 0 ? info : nil
    }
}
