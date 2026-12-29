import Foundation

extension URL {
    /// The entry named exactly `name` in this folder — `name` scalar for scalar, as a listing gave it or a rename
    /// wrote it. `name` may also be several names joined by `/`.
    ///
    /// `appendingPathComponent` decomposes the name it is handed. Where the two spellings of a name are one name
    /// that changes nothing; on a volume that keeps them apart, a path made that way never finds a name stored
    /// composed — or finds the other file. A URL made from the path's bytes keeps them, and so does what reads
    /// through it.
    nonisolated func entry(named name: String, isDirectory: Bool) -> URL {
        let folder = path
        return URL(exactPath: (folder.hasSuffix("/") ? folder : folder + "/") + name, isDirectory: isDirectory)
    }

    /// The place at exactly `path`, scalar for scalar.
    nonisolated init(exactPath path: String, isDirectory: Bool) {
        self = path.withCString { URL(fileURLWithFileSystemRepresentation: $0, isDirectory: isDirectory, relativeTo: nil) }
    }
}

/// Paths taken apart at their slashes, never by character: a slash and a combining mark after it — a name may start with
/// one — are one character to `String`, which then finds neither the slash nor what is before it.
extension String {
    /// The path of the folder the item at this path is in — empty for the top — and the item's name.
    public nonisolated var folderAndName: (folder: String, name: String) {
        guard let slash = utf8.lastIndex(of: UInt8(ascii: "/")) else { return ("", self) }
        return (String(unicodeScalars[..<slash]), String(unicodeScalars[unicodeScalars.index(after: slash)...]))
    }

    /// Whether the item at this path is the one at `folder` or in it, however deep. The two spellings of a name are one
    /// name here.
    nonisolated func isPath(atOrIn folder: String) -> Bool {
        let own = unicodeScalars.split(separator: "/"), other = folder.unicodeScalars.split(separator: "/")
        return own.count >= other.count && zip(own, other).allSatisfy { String($0) == String($1) }
    }
}
