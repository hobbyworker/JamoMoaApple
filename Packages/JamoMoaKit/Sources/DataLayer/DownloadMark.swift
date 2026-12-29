import Darwin
import Domain
import Foundation

/// macOS's mark on a file that came from elsewhere (`com.apple.quarantine`): what makes it check a script or an app
/// the first time it is opened, and refuse one from a developer it doesn't know.
///
/// A rename by a sandboxed app touches that mark, one way or the other. Without
/// `com.apple.security.files.user-selected.executable` macOS marks whatever the app renames as made by the app — and a
/// script that opened before is refused from then on. With it, macOS marks nothing and takes away the mark a file
/// already had: the check a download is due would never come. So the app has the entitlement, and puts back a mark
/// that a rename took away.
///
/// The mark goes back with the download it belongs to (its event identifier); the system writes this app's name in it
/// as the one that made it, and asks for the same check. It can be put back on a file that isn't writable, too. Only
/// `URLResourceValues.quarantineProperties` does this: a sandboxed app can't write the attribute, and carrying it over
/// from another item with `copyfile` sets a flag (`0x04`) with which macOS calls the file damaged, and which stays when
/// the user has let the file open.
nonisolated struct DownloadMark {
    private static let attribute = "com.apple.quarantine"
    /// Set once the user has let the file open: nothing is asked of it any more, so there is nothing to put back.
    private static let isApproved: UInt32 = 0x40

    private let properties: [String: Any]
    /// Whether the mark could go back once a rename took it away. Not where the way to the item is so long that the
    /// system tells nothing of the mark even by the item's number (macOS 14): it takes none there either.
    let canBePutBack: Bool

    /// The mark of the item at `path` — of a link itself, never of what it leads to. `nil` where there is none, or
    /// none that still asks for a check.
    init?(of path: String) {
        guard let mark = Self.read(path) else { return nil }
        // "0083;<time>;<app>;<event>" — the flags come first, in hexadecimal.
        if let flags = UInt32(mark.prefix { $0 != ";" }, radix: 16), flags & Self.isApproved != 0 { return nil }
        // What can't be read by its name is marked as it is, without the download it belongs to.
        let kept = (try? Self.isFoundDecomposed(path)) == true
            ? try? SystemPath.url(of: path).resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties : nil
        properties = kept ?? [:]
        canBePutBack = kept != nil || !SystemPath.isTooLongDecomposed(path)
    }

    /// Puts the mark back on the item at `path` when it has none now.
    ///
    /// Where a volume keeps the two spellings of a name apart, an item with a composed name is left without: macOS
    /// writes the mark to the item with the decomposed name, whichever it is given — the name it opens files by, so on
    /// this Mac the item isn't opened either.
    func putBack(at path: String) throws(FileFailure) {
        guard try Self.isFoundDecomposed(path), Self.read(path) == nil else { return }
        try write(to: path)
    }

    private func write(to path: String) throws(FileFailure) {
        var url = SystemPath.url(of: path)
        var values = URLResourceValues()
        values.quarantineProperties = properties
        do {
            try url.setResourceValues(values)
        } catch {
            throw FileFailure(systemError: error)
        }
    }

    /// Whether, on the volume `item` is to be on, a file moved into its place keeps the mark macOS put on it as it was
    /// made: every file a sandboxed app makes outside the places the user chose is marked as the app's (`0086`), and
    /// moving it to such a place takes that off — but not on an exFAT or FAT disk. The mark stays then, nothing the app
    /// may do takes it off, and it goes on to what is unpacked from an archive: a script or an app in it is "damaged"
    /// to macOS. A file made in its place has none.
    static func staysOnMovedItems(inFolderOf item: URL) -> Bool {
        var volume = statfs()
        guard statfs(item.deletingLastPathComponent().path, &volume) == 0 else { return false }
        return ["exfat", "msdos"].contains(FileSystemRepository.typeName(of: volume))
    }

    private static func read(_ path: String) -> String? {
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = path.withCString { getxattr($0, attribute, &buffer, buffer.count, 0, XATTR_NOFOLLOW) }
        return count < 0 ? nil : String(decoding: buffer[..<count], as: UTF8.self)
    }

    /// Whether the decomposed spelling of `path` leads to the very item at `path` — not to none, nor to another one.
    /// Anything else that keeps it from being found is a failure, not an answer.
    private static func isFoundDecomposed(_ path: String) throws(FileFailure) -> Bool {
        var exact = stat(), decomposed = stat()
        guard lstat(path, &exact) == 0 else { throw FileFailure(posixCode: errno) }
        // Too long to ask by; then the item is told by its number, wherever the spelling doesn't matter.
        if SystemPath.isTooLongDecomposed(path) { return SystemPath.takesEitherSpelling(at: path) }
        guard lstat((path as NSString).fileSystemRepresentation, &decomposed) == 0 else {
            guard errno == ENOENT else { throw FileFailure(posixCode: errno) }
            return false
        }
        // A file made a moment ago can have two numbers on an exFAT disk, one under each spelling (macOS 14): a file
        // gets another there with its first contents, and what the system remembers of it keeps the first.
        return exact.st_dev == decomposed.st_dev
            && (exact.st_ino == decomposed.st_ino || SystemPath.takesEitherSpelling(at: path))
    }
}
