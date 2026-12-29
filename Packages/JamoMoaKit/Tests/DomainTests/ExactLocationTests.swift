@testable import Domain
import Foundation
import Testing

/// A place made from an entry's exact name keeps the name scalar for scalar — what `appendingPathComponent`, which
/// decomposes the name it is handed, does not.
struct ExactLocationTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    private func scalars(_ text: String) -> [Unicode.Scalar] { Array(text.unicodeScalars) }

    @Test func keepsAComposedNameComposed() {
        let folder = URL(fileURLWithPath: "/box", isDirectory: true)
        let entry = folder.entry(named: "\(nfc).txt", isDirectory: false)

        #expect(scalars(entry.path) == scalars("/box/\(nfc).txt"))
        #expect(scalars(entry.lastPathComponent) == scalars("\(nfc).txt"))
        // The way `URL` appends, for contrast: the name comes out decomposed.
        #expect(scalars(folder.appendingPathComponent("\(nfc).txt").path) == scalars("/box/\(nfd).txt"))
    }

    @Test func keepsADecomposedNameDecomposed() {
        let entry = URL(fileURLWithPath: "/box").entry(named: "\(nfd).txt", isDirectory: false)
        #expect(scalars(entry.path) == scalars("/box/\(nfd).txt"))
    }

    /// The folder an entry is in comes back exact as well — it is where the entry's rename happens.
    @Test func theFolderOfAnEntryStaysExact() {
        let folder = URL(fileURLWithPath: "/box").entry(named: "\(nfc)-dir", isDirectory: true)
        let entry = folder.entry(named: "\(nfd).txt", isDirectory: false)

        #expect(scalars(entry.deletingLastPathComponent().path) == scalars("/box/\(nfc)-dir"))
        #expect(scalars(entry.path) == scalars("/box/\(nfc)-dir/\(nfd).txt"))
        #expect(folder.hasDirectoryPath)
        #expect(!entry.hasDirectoryPath)
    }

    @Test func takesSeveralNamesAtOnceAndTheRootFolder() {
        let entry = URL(fileURLWithPath: "/box").entry(named: "\(nfc)-dir/\(nfc).txt", isDirectory: false)
        #expect(scalars(entry.path) == scalars("/box/\(nfc)-dir/\(nfc).txt"))

        #expect(URL(fileURLWithPath: "/").entry(named: "a.txt", isDirectory: false).path == "/a.txt")
    }

    /// Whichever spelling a place was made with, its path is the same `String` — what the lists match items by.
    @Test func pathsStillMatchAsStrings() {
        let folder = URL(fileURLWithPath: "/box")
        #expect(folder.entry(named: "\(nfc).txt", isDirectory: false).path
                == folder.appendingPathComponent("\(nfc).txt").path)
    }

    /// A name may start with a combining mark, which is one character with the slash before it: a path is taken apart at
    /// its slashes all the same.
    @Test func aPathComesApartAtEverySlash() {
        let mark = "\u{0301}a"
        let parts = "/box/\(mark)".folderAndName
        #expect(parts.folder == "/box")
        #expect(scalars(parts.name) == scalars(mark))
        #expect("/a".folderAndName.folder.isEmpty && "/".folderAndName.folder.isEmpty)

        #expect("/box/\(mark)/b".isPath(atOrIn: "/box/\(mark)"))
        #expect("/box/\(mark)".isPath(atOrIn: "/box"))
        #expect("/box/\(nfc)/b".isPath(atOrIn: "/box/\(nfd)"))
        #expect("/box".isPath(atOrIn: "/box") && "/box".isPath(atOrIn: "/"))
        #expect(!"/boxes/b".isPath(atOrIn: "/box") && !"/box".isPath(atOrIn: "/box/b"))
    }
}
