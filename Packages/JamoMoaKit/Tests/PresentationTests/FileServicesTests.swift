import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// File details for cells and sorting, and conversions without a window.
struct FileServicesTests {
    @Test func cellsReadAfreshButSortKeysAreKept() {
        let reader = FakeMetadataReader(["/d/a.txt": FileMetadata(kind: "Text", size: 5),
                                         "/d/sub": FileMetadata(kind: "Folder", size: 96)])
        let details = FileDetails(readMetadata: ReadFileMetadataUseCase(reader: reader), language: .fixed)
        let file = ItemRow(NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/d/a.txt"), rawName: "a.txt",
                                             isDirectory: false))
        let folder = ItemRow(NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/d/sub"), rawName: "sub",
                                               isDirectory: true))

        #expect(details.current(of: file) == FileInfo(kind: "Text", size: 5))
        #expect(details.current(of: file) != nil)
        #expect(reader.readCount == 2)

        #expect(details.sortKey(of: file).size == 5)
        #expect(details.sortKey(of: file).size == 5)
        #expect(reader.readCount == 3)                       // read once for sorting
        #expect(details.sortKey(of: folder).size == nil)     // a folder has no size here
    }

    @Test func handedOverFilesAreHeldForTheWholeRun() {
        let fs = InMemoryFileSystem()
        let nfd = "한글".decomposedStringWithCanonicalMapping
        fs.add("/in/\(nfd).txt")
        let access = FakeScopedAccess()
        let conversion = FileConversion(normalizer: HeadlessNormalizer(fileSystem: fs, access: access, newID: SequentialIDs().source))

        let result = conversion.runHoldingAccess([URL(fileURLWithPath: "/in/\(nfd).txt")], direction: .compose,
                                                 recursesIntoFolders: false)

        #expect(result.convertedCount == 1)
        #expect(access.heldPaths.isEmpty)                    // given back after the run
    }

    /// A Finder service converts the selection only — a folder handed over changes its own name, and what is inside
    /// keeps its own. The caller has no way to choose otherwise.
    @Test func aServiceConvertsTheSelectionOnly() {
        let fs = InMemoryFileSystem()
        let nfd = "한글".decomposedStringWithCanonicalMapping
        let nfc = "한글"
        fs.add("/in/\(nfd)", isDirectory: true)
        fs.add("/in/\(nfd)/\(nfd).txt")
        fs.add("/in/\(nfd)/\(nfd)", isDirectory: true)
        fs.add("/in/\(nfd)/\(nfd)/\(nfd).txt")
        fs.add("/in/\(nfd).txt")
        let conversion = FileConversion(normalizer: HeadlessNormalizer(fileSystem: fs, access: FakeScopedAccess(),
                                                                       newID: SequentialIDs().source))

        let result = conversion.runFromService([URL(fileURLWithPath: "/in/\(nfd)"),
                                                URL(fileURLWithPath: "/in/\(nfd).txt")], direction: .compose)

        #expect(result.convertedCount == 2)                  // the folder's own name and the file beside it
        #expect(fs.exists("/in/\(nfc)"))
        #expect(fs.exists("/in/\(nfc).txt"))
        #expect(fs.exists("/in/\(nfc)/\(nfd).txt"))          // what is inside keeps its name
        #expect(fs.exists("/in/\(nfc)/\(nfd)/\(nfd).txt"))
    }

    /// A service composes nothing where the file would no longer open from the Finder — the window the service was
    /// picked in. It says how many it left for the review window.
    @Test func aServiceLeavesANameThatComposingWouldTakeOutOfReach() {
        let fs = InMemoryFileSystem()
        let nfd = "한글".decomposedStringWithCanonicalMapping
        fs.add("/nfs/\(nfd).txt")
        fs.add("/mac/\(nfd).txt")
        fs.keepSpellingsApart(under: "/nfs")
        let conversion = FileConversion(normalizer: HeadlessNormalizer(fileSystem: fs, access: FakeScopedAccess(),
                                                                       newID: SequentialIDs().source))

        let result = conversion.runFromService([URL(fileURLWithPath: "/nfs/\(nfd).txt"),
                                                URL(fileURLWithPath: "/mac/\(nfd).txt")], direction: .compose)

        #expect(result.convertedCount == 1)
        #expect(result.heldBackCount == 1)
        #expect(result.failedCount == 0)
        #expect(fs.exists("/nfs/\(nfd).txt"))
        #expect(fs.exists("/mac/한글.txt"))
    }

    /// Nor does it where a rename might cost the file: that is counted the same way, and the row in the review window
    /// says why.
    @Test func aServiceLeavesANameWhoseRenameMightCostTheFile() {
        let fs = InMemoryFileSystem()
        let nfd = "한글".decomposedStringWithCanonicalMapping
        fs.add("/fuse/\(nfd).txt")
        fs.add("/mac/\(nfd).txt")
        fs.declareUnsafeToRename(under: "/fuse")
        // Under the sandbox a service gets the files without their folders.
        fs.failListing(of: "/fuse")
        fs.failListing(of: "/mac")
        let conversion = FileConversion(normalizer: HeadlessNormalizer(fileSystem: fs, access: FakeScopedAccess(),
                                                                       newID: SequentialIDs().source))

        let result = conversion.runFromService([URL(fileURLWithPath: "/fuse/\(nfd).txt"),
                                                URL(fileURLWithPath: "/mac/\(nfd).txt")], direction: .compose)

        #expect(result.convertedCount == 1)
        #expect(result.heldBackCount == 1)
        #expect(result.failedCount == 0)
        #expect(fs.exists("/fuse/\(nfd).txt"))
        #expect(fs.exists("/mac/한글.txt"))
    }

    @Test func textConvertsWithoutFiles() {
        let nfd = "한글".decomposedStringWithCanonicalMapping
        #expect(Array(ConversionDirection.compose.convert(nfd).unicodeScalars) == Array("한글".unicodeScalars))
        #expect(Array(ConversionDirection.decompose.convert("한글").unicodeScalars) == Array(nfd.unicodeScalars))
    }
}
