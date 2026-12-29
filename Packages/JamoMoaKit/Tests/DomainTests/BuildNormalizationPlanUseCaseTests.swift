@testable import Domain
import Fakes
import Foundation
import Testing

struct BuildNormalizationPlanUseCaseTests {
    /// "한글" in precomposed (NFC) form.
    private let nfc = "한글"
    /// The same syllables decomposed (NFD), as macOS historically stored them.
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    private func makeSUT(_ fs: InMemoryFileSystem) -> BuildNormalizationPlanUseCase {
        BuildNormalizationPlanUseCase(fileSystem: fs, newID: SequentialIDs().source)
    }

    @Test func classifiesDecomposedNameAsDecomposed() {
        let fs = InMemoryFileSystem()
        let path = "/test/\(nfd).txt"
        fs.add(path)

        let plan = makeSUT(fs)([URL(fileURLWithPath: path)])

        #expect(plan.items.count == 1)
        #expect(plan.items[0].state == .decomposed)
        #expect(Array(plan.items[0].normalizedName.unicodeScalars)
                == Array("\(nfc).txt".unicodeScalars))
    }

    @Test func classifiesNFCNameAsComposedUsingRawBytes() {
        // The raw on-disk name is genuinely NFC — only reachable because the
        // gateway reports raw bytes rather than a Foundation-decomposed URL. It
        // has composable content, so it's `.composed` (and can be decomposed).
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfc).txt")

        let plan = makeSUT(fs)([URL(fileURLWithPath: "/test/\(nfc).txt")])

        #expect(plan.items.count == 1)
        #expect(plan.items[0].state == .composed)
    }

    @Test func classifiesAsciiNameAsNeutral() {
        let fs = InMemoryFileSystem()
        fs.add("/test/report.txt")

        let plan = makeSUT(fs)([URL(fileURLWithPath: "/test/report.txt")])

        #expect(plan.items[0].state == .neutral)
    }

    @Test func listsChildrenBeforeTheirParentDirectory() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")

        let plan = makeSUT(fs)([URL(fileURLWithPath: dir)])

        #expect(plan.items.count == 2)
        #expect(plan.items[0].isDirectory == false) // child first
        #expect(plan.items[1].isDirectory == true)  // parent last
    }

    /// Hidden the way the file manager hides it — a leading dot, or the hidden flag — is the same whether the entry
    /// was handed over itself or found inside a folder: never listed, so never renamed. A hidden folder is still walked
    /// into, and what is visible inside it is listed.
    @Test func skipsHiddenEntriesButRecursesIntoHiddenDirectories() {
        let fs = InMemoryFileSystem()
        let dotDir = "/test/.hidden"
        fs.add(dotDir, isDirectory: true)
        fs.add("\(dotDir)/\(nfd).txt")
        let flaggedDir = "/test/\(nfd)-flagged"
        fs.add(flaggedDir, isDirectory: true, hasHiddenFlag: true)
        fs.add("\(flaggedDir)/\(nfd)-shown.txt")
        fs.add("\(flaggedDir)/\(nfd)-inside.txt", hasHiddenFlag: true)   // found inside a folder
        fs.add("/test/.\(nfd)")
        fs.add("/test/\(nfd)-dropped.txt", hasHiddenFlag: true)           // handed over itself

        let plan = makeSUT(fs)([dotDir, flaggedDir, "/test/.\(nfd)", "/test/\(nfd)-dropped.txt"]
            .map { URL(fileURLWithPath: $0) })

        #expect(plan.items.count == 2)
        #expect(Set(plan.items.map(\.url.path)) == ["\(dotDir)/\(nfd).txt", "\(flaggedDir)/\(nfd)-shown.txt"])
    }

    @Test func listsTopLevelAppBundleButDoesNotEnterIt() {
        let fs = InMemoryFileSystem()
        let bundle = "/test/\(nfd).app"
        fs.add(bundle, isDirectory: true)
        fs.add("\(bundle)/\(nfd).txt")

        let plan = makeSUT(fs)([URL(fileURLWithPath: bundle)])

        #expect(plan.items.count == 1)
        #expect(plan.items[0].rawName == "\(nfd).app")
    }

    @Test func doesNotRecurseIntoFoldersWhenRecursionDisabled() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")

        let plan = makeSUT(fs)([URL(fileURLWithPath: dir)], recursesIntoFolders: false)

        // Only the folder itself is listed; its contents are left out.
        #expect(plan.items.count == 1)
        #expect(plan.items[0].isDirectory)
        #expect(plan.items[0].rawName == nfd)
    }

    @Test func skipsNestedAppBundleEntirely() {
        let fs = InMemoryFileSystem()
        let dir = "/test/folder"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).app", isDirectory: true)
        fs.add("\(dir)/\(nfd).app/\(nfd).txt")

        let plan = makeSUT(fs)([URL(fileURLWithPath: dir)])

        // Only "folder" itself is listed; the nested .app and its contents are not.
        #expect(plan.items.count == 1)
        #expect(plan.items[0].rawName == "folder")
    }

    @Test func listsPlainFileNamedDotAppInsideFolder() {
        // The nested-bundle skip is for *directories* named `*.app` — a plain
        // file that happens to end in ".app" is an ordinary item and must not
        // silently vanish from the plan.
        let fs = InMemoryFileSystem()
        let dir = "/test/folder"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).app")

        let plan = makeSUT(fs)([URL(fileURLWithPath: dir)])

        #expect(plan.items.count == 2)
        #expect(plan.items[0].rawName == "\(nfd).app")
    }

    @Test func skipsNestedAppBundleCaseInsensitively() {
        // LaunchServices treats `.APP`/`.App` as bundles too.
        let fs = InMemoryFileSystem()
        let dir = "/test/folder"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).APP", isDirectory: true)
        fs.add("\(dir)/\(nfd).APP/\(nfd).txt")

        let plan = makeSUT(fs)([URL(fileURLWithPath: dir)])

        #expect(plan.items.count == 1)
        #expect(plan.items[0].rawName == "folder")
    }

    @Test func recordsScanFailureForUnreadableTopLevelItem() {
        // An unreadable drop must not silently vanish — it surfaces as a
        // scan failure so the UI can warn instead of looking complete.
        let fs = InMemoryFileSystem()
        fs.add("/test/readable.txt")

        let plan = makeSUT(fs)([
            URL(fileURLWithPath: "/test/readable.txt"),
            URL(fileURLWithPath: "/test/missing.txt"),
        ])

        #expect(plan.items.count == 1)
        #expect(plan.scanFailures.count == 1)
        #expect(plan.scanFailures[0].path == "/test/missing.txt")
        // The gateway's own error is kept as the reason — the screen words it.
        #expect(plan.scanFailures[0].failure == FileFailure.fake(.fileNoSuchFile))
    }

    @Test func recordsScanFailureWhenDirectoryListingFails() {
        // An EACCES folder is *not* an empty folder: the folder itself stays
        // listed (its own name is still normalizable), and the unreadable
        // contents are reported as a scan failure.
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")
        fs.failListing(of: dir)

        let plan = makeSUT(fs)([URL(fileURLWithPath: dir)])

        #expect(plan.items.count == 1)
        #expect(plan.items[0].isDirectory)
        #expect(plan.scanFailures.count == 1)
        #expect(plan.scanFailures[0].path == dir)
    }

    /// A folder that holds a name twice is walked again: each of the two keeps its own identity, whichever comes
    /// first — found by the spelling where there are two, and one each where they read alike.
    @Test func aWalkRepeatedKeepsApartTwoItemsOfOneName() {
        let nfc = "한글", nfd = "한글".decomposedStringWithCanonicalMapping
        let ids = SequentialIDs()
        func item(_ name: String, _ keeping: NameKeeping) -> NormalizationItem {
            NormalizationItem(id: ids.source(), url: URL(fileURLWithPath: "/box").entry(named: name, isDirectory: false),
                              rawName: name, isDirectory: false, nameKeeping: keeping)
        }
        let box = URL(fileURLWithPath: "/box")

        let apart = Listing([nfc, nfd], .spellingsApart)
        let before = [item(nfd, .spellingsApart), item(nfc, .spellingsApart)]
        let again = BuildNormalizationPlanUseCase(fileSystem: apart, newID: ids.source)(
            [box], recursesIntoFolders: true, keepingIdentitiesOf: before)
        #expect(again.items.prefix(2).map(\.id) == [before[1].id, before[0].id])

        let alike = Listing([nfd, nfd], .composed)
        let two = [item(nfd, .composed), item(nfd, .composed)]
        let repeated = BuildNormalizationPlanUseCase(fileSystem: alike, newID: ids.source)(
            [box], recursesIntoFolders: true, keepingIdentitiesOf: two)
        #expect(repeated.items.prefix(2).map(\.id) == two.map(\.id))
    }

    /// One folder whose listing is given, name by name.
    private struct Listing: FileSystemGateway {
        let names: [String]
        let nameKeeping: NameKeeping

        init(_ names: [String], _ nameKeeping: NameKeeping) {
            self.names = names
            self.nameKeeping = nameKeeping
        }

        func rawEntry(at url: URL) throws(FileFailure) -> RawEntry {
            RawEntry(rawName: url.lastPathComponent, isDirectory: true, hasHiddenFlag: false)
        }

        func rawEntries(inDirectory url: URL) throws(FileFailure) -> [RawEntry] {
            names.map { RawEntry(rawName: $0, isDirectory: false, hasHiddenFlag: false, nameKeeping: nameKeeping) }
        }

        func rename(_ currentName: String, in folder: URL, to newName: String) throws(FileFailure) {}
        func isSameItem(_ one: URL, _ other: URL) -> Bool { false }
        func isInside(_ place: URL, folder: URL) -> Bool { false }
        func endRenames() {}
    }

    @Test func includesEveryItemRegardlessOfState() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfd).txt")
        fs.add("/test/plain.txt")

        let plan = makeSUT(fs)([
            URL(fileURLWithPath: "/test/\(nfd).txt"),
            URL(fileURLWithPath: "/test/plain.txt"),
        ])

        #expect(plan.items.count == 2)
        #expect(plan.composableCount == 1)
    }
}
