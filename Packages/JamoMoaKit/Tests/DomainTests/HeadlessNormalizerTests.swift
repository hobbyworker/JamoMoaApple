@testable import Domain
import Fakes
import Foundation
import Testing

struct HeadlessNormalizerTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    private func makeSUT(_ fs: InMemoryFileSystem) -> HeadlessNormalizer {
        HeadlessNormalizer(fileSystem: fs, access: FakeScopedAccess(), newID: SequentialIDs().source)
    }

    @Test func composeCountsConvertedAndUntouched() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfd)-a.txt")
        fs.add("/test/\(nfd)-b.txt")
        fs.add("/test/\(nfc).txt")     // already composed
        fs.add("/test/plain.txt")      // neutral

        let result = makeSUT(fs).run(
            [URL(fileURLWithPath: "/test/\(nfd)-a.txt"),
             URL(fileURLWithPath: "/test/\(nfd)-b.txt"),
             URL(fileURLWithPath: "/test/\(nfc).txt"),
             URL(fileURLWithPath: "/test/plain.txt")],
            direction: .compose, recursesIntoFolders: true)

        #expect(result == HeadlessNormalizationResult(
            convertedCount: 2, failedCount: 0, scanFailureCount: 0, untouchedCount: 2))
        #expect(fs.exists("/test/\(nfc)-a.txt"))
        #expect(fs.exists("/test/\(nfd)-a.txt") == false)
    }

    /// A run without a review step says how many names it left as they are because of their volume: where a rename
    /// might cost the file, where the volume stores every name decomposed, and where the name still reads as it did.
    /// None is among the converted, nor among what had nothing to do.
    @Test func countsApartWhatItsVolumeKeepsAsItIs() {
        let fs = InMemoryFileSystem()
        fs.add("/fuse/box", isDirectory: true)
        fs.add("/fuse/box/\(nfd)-a.txt")
        fs.add("/fuse/box/plain.txt")
        fs.add("/hfs/\(nfd)-b.txt")
        fs.add("/mac/\(nfd)-c.txt")
        fs.declareUnsafeToRename(under: "/fuse")
        fs.keepNamesInOwnForm(under: "/hfs", declared: .decomposed)

        let composed = makeSUT(fs).run(
            [URL(fileURLWithPath: "/fuse/box"), URL(fileURLWithPath: "/hfs/\(nfd)-b.txt"),
             URL(fileURLWithPath: "/mac/\(nfd)-c.txt")],
            direction: .compose, recursesIntoFolders: true)

        #expect(composed == HeadlessNormalizationResult(
            convertedCount: 1, failedCount: 0, scanFailureCount: 0, untouchedCount: 2, heldBackCount: 2))
        #expect(fs.exists("/fuse/box/\(nfd)-a.txt"))
        #expect(fs.exists("/mac/\(nfc)-c.txt"))
        #expect(fs.renameCount == 1)

        fs.add("/dav/box", isDirectory: true)
        fs.add("/dav/box/\(nfc)-d.txt")
        fs.keepNamesInOwnForm(under: "/dav", declared: .spellingsApart, readingComposed: true)
        let decomposed = makeSUT(fs).run([URL(fileURLWithPath: "/dav/box")],
                                         direction: .decompose, recursesIntoFolders: true)
        #expect(decomposed == HeadlessNormalizationResult(
            convertedCount: 0, failedCount: 0, scanFailureCount: 0, untouchedCount: 1, heldBackCount: 1))
    }

    /// A run without a review step doesn't compose a name where that takes the item out of the system's reach: it
    /// leaves it, and counts it apart from what had nothing to do. Decomposing there goes ahead.
    @Test func holdsBackWhatComposingWouldTakeOutOfSight() {
        let fs = InMemoryFileSystem()
        fs.add("/nfs/box", isDirectory: true)
        fs.add("/nfs/box/\(nfd)-a.txt")
        fs.add("/nfs/box/\(nfc)-b.txt")
        fs.add("/nfs/box/plain.txt")
        fs.add("/mac/\(nfd)-c.txt")
        fs.keepSpellingsApart(under: "/nfs")

        let composed = makeSUT(fs).run(
            [URL(fileURLWithPath: "/nfs/box"), URL(fileURLWithPath: "/mac/\(nfd)-c.txt")],
            direction: .compose, recursesIntoFolders: true)

        #expect(composed == HeadlessNormalizationResult(
            convertedCount: 1, failedCount: 0, scanFailureCount: 0, untouchedCount: 3, heldBackCount: 1))
        #expect(fs.exists("/nfs/box/\(nfd)-a.txt"))             // left as it was
        #expect(fs.exists("/mac/\(nfc)-c.txt"))

        let decomposed = makeSUT(fs).run([URL(fileURLWithPath: "/nfs/box")],
                                         direction: .decompose, recursesIntoFolders: true)
        #expect(decomposed == HeadlessNormalizationResult(
            convertedCount: 1, failedCount: 0, scanFailureCount: 0, untouchedCount: 3))
        #expect(fs.exists("/nfs/box/\(nfd)-b.txt"))
    }

    @Test func decomposeDirectionConvertsComposedItems() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfc).txt")
        fs.add("/test/plain.txt")

        let result = makeSUT(fs).run(
            [URL(fileURLWithPath: "/test/\(nfc).txt"),
             URL(fileURLWithPath: "/test/plain.txt")],
            direction: .decompose, recursesIntoFolders: true)

        #expect(result.convertedCount == 1)
        #expect(result.untouchedCount == 1)
        #expect(fs.exists("/test/\(nfd).txt"))
    }

    @Test func recursesIntoFoldersWhenAsked() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")

        let result = makeSUT(fs).run([URL(fileURLWithPath: dir)], direction: .compose, recursesIntoFolders: true)

        #expect(result.convertedCount == 2) // child + the folder itself
        #expect(fs.exists("/test/\(nfc)/\(nfc).txt"))
    }

    @Test func nonRecursiveTouchesOnlyTheFolderItself() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")

        let result = makeSUT(fs).run(
            [URL(fileURLWithPath: dir)], direction: .compose, recursesIntoFolders: false)

        #expect(result.convertedCount == 1)
        // The folder was renamed to NFC; the child kept its NFD name inside it.
        #expect(fs.exists("/test/\(nfc)/\(nfd).txt"))
    }

    @Test func scanFailuresAreCountedAndTheFolderItselfStillConverts() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")
        fs.failListing(of: dir)

        let result = makeSUT(fs).run([URL(fileURLWithPath: dir)], direction: .compose, recursesIntoFolders: true)

        #expect(result.scanFailureCount == 1)
        #expect(result.convertedCount == 1) // the folder's own name
        #expect(fs.exists("/test/\(nfc)"))
    }

    @Test func renameFailureCountsAsFailedNotConverted() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfd)-ok.txt")
        fs.add("/test/\(nfd)-stuck.txt")
        fs.failRename(of: "/test/\(nfd)-stuck.txt")

        let result = makeSUT(fs).run(
            [URL(fileURLWithPath: "/test/\(nfd)-ok.txt"),
             URL(fileURLWithPath: "/test/\(nfd)-stuck.txt")],
            direction: .compose, recursesIntoFolders: true)

        #expect(result.convertedCount == 1)
        #expect(result.failedCount == 1)
        #expect(fs.exists("/test/\(nfd)-stuck.txt")) // untouched on failure
    }
}
