import Darwin
import Domain
import Foundation

/// Files that count as written only once the volume has all of them.
///
/// A volume takes what it is handed and stores it afterwards, and there is no single call that tells when that fails. A
/// full one gives itself away like this:
///
/// - **exFAT and FAT on macOS 14** take every `write`, and `fsync` and `close` succeed — the file is empty once the disk
///   is mounted again. Only `ftruncate`, asked to give the file the length it has, says that there is no room.
/// - **SMB** tells at `close`, and on macOS 14 only after an `fsync` — which itself says nothing there, and on macOS 27
///   that the server is gone.
/// - **NFS** tells at `write`, `fsync` or `close`, whichever comes first — but an `ftruncate` before them swallows it.
/// - **WebDAV** tells at `fsync` alone. `close` succeeds, and so does `copyfile`: what is there is an empty file, which
///   may show the length it should have had for a while.
nonisolated enum WrittenFile {
    /// Closes the file at `path`, written to its end, `length` bytes. Returns the `errno` of what kept them from being
    /// stored, or `nil` when they are. The order of the calls matters — see above.
    static func close(_ descriptor: Int32, at path: String, length: Int64) -> Int32? {
        let failures = [store(descriptor), code(of: ftruncate(descriptor, length)), code(of: Darwin.close(descriptor))]
            .compactMap(\.self)
        guard failures.isEmpty else { return failures.first { $0 == ENOSPC || $0 == EDQUOT } ?? failures[0] }
        var info = stat()
        return lstat(path, &info) == 0 && info.st_size == length ? nil : EIO
    }

    /// Has the volume store what was written to a file so far. Returns the `errno` when it says that it can't.
    static func store(_ descriptor: Int32) -> Int32? {
        switch code(of: fsync(descriptor)) {
        // The file could be made and written to: a server that then refuses what is in it — a full one, say — has a
        // trouble of its own, and there is no lock or permission to look for.
        case EPERM, EACCES: EIO
        case let code:      code
        }
    }

    /// Whether `copyfile` fails, on the volume `item` is to be on, when what it copied can't be stored. It does on the
    /// kinds it was tried on when full, WebDAV aside; any other is asked for each file, which takes its time.
    static func isCopyfileToldOfLosses(inFolderOf item: URL) -> Bool {
        var volume = statfs()
        guard statfs(item.deletingLastPathComponent().path, &volume) == 0 else { return false }
        return ["apfs", "hfs", "exfat", "msdos", "smbfs", "nfs"].contains(FileSystemRepository.typeName(of: volume))
    }

    /// Writes `data` as the file at `url`. What was there gives way only once all of it is stored.
    static func write(_ data: Data, to url: URL) throws(FileFailure) {
        let folder = try workFolder(for: url)
        let path = folder.path + "/new"
        defer { UnfinishedItems.remove(folder, made: [path]) }

        let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw FileFailure(posixCode: errno) }
        do {
            try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).write(contentsOf: data)
        } catch {
            Darwin.close(descriptor)
            throw FileFailure(systemError: error)
        }
        if let code = close(descriptor, at: path, length: Int64(data.count)) { throw FileFailure(posixCode: code) }

        let status = url.withUnsafeFileSystemRepresentation { place in place.map { rename(path, $0) } ?? -1 }
        guard status == 0 else { throw FileFailure(posixCode: errno) }
    }

    /// A folder of its own on the volume `url` is on, for writing what is to be renamed into that place.
    static func workFolder(for url: URL) throws(FileFailure) -> URL {
        do {
            return try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                               appropriateFor: url, create: true)
        } catch {
            throw FileFailure(systemError: error)
        }
    }

    /// The `errno` of a failed call. A volume that doesn't know the call says nothing about what was written.
    private static func code(of status: Int32) -> Int32? {
        status == 0 || errno == ENOTSUP || errno == ENOSYS ? nil : errno
    }
}
