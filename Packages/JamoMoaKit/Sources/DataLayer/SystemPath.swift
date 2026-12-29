import Darwin
import Domain
import Foundation

/// Paths as the system takes them: a call takes fewer than `PATH_MAX` bytes.
///
/// A composed Hangul syllable is three of them, a decomposed one six or nine. So a few folders with long decomposed
/// names, one inside another, put what is below them out of a path's reach — on the very disk that holds it. Where the
/// two spellings of a name are one name, the composed spelling leads to the same place in as little as a third.
nonisolated enum SystemPath {
    private static let limit = Int(PATH_MAX)

    /// The path to look `path` up by: itself, or its composed spelling where it is too long as it is spelled — with
    /// `room` bytes more to come after it — and the volume finds a name under either spelling. A name that is to be
    /// changed isn't part of what is handed over: it goes after, as it is stored.
    static func reaching(_ path: String, room: Int = 0) -> String {
        guard path.utf8.count + room >= limit else { return path }
        let composed = NameForm.composed(path)
        return takesEitherSpelling(at: composed) ? composed : path
    }

    /// A URL for Foundation, which decomposes the path it is handed whatever its spelling: the exact bytes, or —
    /// where the decomposed ones are too many — the item by its number on its volume.
    static func url(of path: String) -> URL {
        var info = stat()
        guard isTooLongDecomposed(path), lstat(path, &info) == 0 else { return exactURL(path) }
        return exactURL("/.vol/\(info.st_dev)/\(info.st_ino)")
    }

    /// Whether the path is one Foundation can't hand to the system.
    static func isTooLongDecomposed(_ path: String) -> Bool {
        // The decomposed form of a name is three times as long as any other at most.
        path.utf8.count * 3 >= limit && path.decomposedStringWithCanonicalMapping.utf8.count >= limit
    }

    /// Whether the volume the item is on finds a name under either of its spellings — `false` where its kind leaves
    /// that open, or the item isn't there.
    static func takesEitherSpelling(at path: String) -> Bool {
        var volume = statfs()
        guard statfs(path, &volume) == 0 else { return false }
        let type = FileSystemRepository.typeName(of: volume)
        return type == "apfs" || FileSystemRepository.nameKeeping(volumeType: type) != .asWritten
    }

    /// What `read` finds at `path`: under the path as it is spelled, or — where that finds nothing — under its
    /// decomposed spelling, on a volume that finds a name under either.
    ///
    /// A share hands its names back decomposed, and for a while after one of its folders was listed the system
    /// answers for a name in it from that list: an item that is there isn't found under the composed spelling.
    static func underEitherSpelling<Found>(_ path: String,
                                           takesEitherSpelling: (String) -> Bool = takesEitherSpelling(at:),
                                           read: (String) -> Found?) -> Found? {
        if let found = read(path) { return found }
        let decomposed = NameForm.decomposed(path)
        guard !decomposed.unicodeScalars.elementsEqual(path.unicodeScalars), takesEitherSpelling(decomposed) else {
            return nil
        }
        return read(decomposed)
    }

    private static func exactURL(_ path: String) -> URL {
        path.withCString { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: false, relativeTo: nil) }
    }
}
