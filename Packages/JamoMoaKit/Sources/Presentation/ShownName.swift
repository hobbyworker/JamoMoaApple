import Foundation

/// A name as Finder shows it.
///
/// Neither side lets a name hold the character it separates folders with — `/` on disk, `:` in Finder — so macOS stands
/// one in for the other: what Finder shows as `16/9.txt` is `16:9.txt` on disk. A name on disk holds no `/`, so nothing
/// else in it can be taken for one.
///
/// For one name, where it is shown. A path keeps the `:` — a `/` there would read as another folder — and so does
/// whatever is renamed, copied or written.
nonisolated enum ShownName {
    static func of(_ name: String) -> String {
        guard name.utf8.contains(UInt8(ascii: ":")) else { return name }
        // By scalars: a `:` with a mark after it is one `Character`, and not equal to `:`.
        return String(String.UnicodeScalarView(name.unicodeScalars.map { $0 == ":" ? "/" : $0 }))
    }
}
