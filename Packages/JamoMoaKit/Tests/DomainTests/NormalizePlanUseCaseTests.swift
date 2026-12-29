@testable import Domain
import Fakes
import Foundation
import Testing

struct NormalizePlanUseCaseTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    private func makeSUT(_ fs: InMemoryFileSystem) -> NormalizePlanUseCase {
        NormalizePlanUseCase(fileSystem: fs)
    }

    /// Builds a real plan through the build use case so these exercise the same
    /// item shape the app produces.
    private func plan(for urls: [URL], in fs: InMemoryFileSystem) -> NormalizationPlan {
        BuildNormalizationPlanUseCase(fileSystem: fs, newID: SequentialIDs().source)(urls)
    }

    // MARK: - Compose (NFD → NFC)

    @Test func composesDecomposedItemToNFCOnDisk() {
        let fs = InMemoryFileSystem()
        let original = "/test/\(nfd).txt"
        fs.add(original)
        let built = plan(for: [URL(fileURLWithPath: original)], in: fs)

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.items[0].state == .composed)
        #expect(fs.exists("/test/\(nfc).txt"))
        #expect(fs.exists(original) == false)
    }

    @Test func composeLeavesAlreadyComposedItemsUntouched() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfc).txt")
        let built = plan(for: [URL(fileURLWithPath: "/test/\(nfc).txt")], in: fs)

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.items[0].state == .composed) // already composed, unchanged
        #expect(fs.exists("/test/\(nfc).txt"))
    }

    @Test func composesChildrenBeforeParentSoNestedPathsStayValid() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")
        let built = plan(for: [URL(fileURLWithPath: dir)], in: fs)

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.failedCount == 0)
        #expect(fs.exists("/test/\(nfc)/\(nfc).txt"))
        #expect(fs.exists(dir) == false)
    }

    @Test func composesOnlyTheRequestedItem() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfd)-a.txt")
        fs.add("/test/\(nfd)-b.txt")
        let built = plan(for: [
            URL(fileURLWithPath: "/test/\(nfd)-a.txt"),
            URL(fileURLWithPath: "/test/\(nfd)-b.txt"),
        ], in: fs)

        let result = makeSUT(fs)(built, itemIDs: [built.items[0].id], direction: .compose)

        #expect(result.items[0].state == .composed)
        #expect(result.items[1].state == .decomposed)
    }

    @Test func recordsFailureButKeepsFormWhenComposeThrows() {
        let fs = InMemoryFileSystem() // empty — the item does not exist on disk
        let orphan = NormalizationItem(
            id: UUID(), url: URL(fileURLWithPath: "/missing/\(nfd).txt"),
            rawName: "\(nfd).txt",
            isDirectory: false
        )
        let built = NormalizationPlan(items: [orphan])

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.failedCount == 1)
        #expect(result.items[0].failure == FileFailure.fake(.fileNoSuchFile))
        // A failed rename leaves the file (and form) untouched.
        #expect(result.items[0].state == .decomposed)
    }

    @Test func rebasesNestedItemURLsWhenParentIsComposedFirst() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")
        let built = plan(for: [URL(fileURLWithPath: dir)], in: fs)
        // built.items == [child, dir]
        let childID = built.items[0].id
        let dirID = built.items[1].id

        let afterDir = makeSUT(fs)(built, itemIDs: [dirID], direction: .compose)
        #expect(afterDir.items[1].state == .composed)
        #expect(afterDir.items[0].state == .decomposed)

        let afterChild = makeSUT(fs)(afterDir, itemIDs: [childID], direction: .compose)
        #expect(afterChild.items[0].state == .composed)
        #expect(afterChild.failedCount == 0)
        #expect(fs.exists("/test/\(nfc)/\(nfc).txt"))
    }

    // MARK: - Decompose (NFC → NFD)

    @Test func decomposesComposedItemBackToNFDOnDisk() {
        let fs = InMemoryFileSystem()
        let original = "/test/\(nfd).txt"
        fs.add(original)
        let built = plan(for: [URL(fileURLWithPath: original)], in: fs)
        let composed = makeSUT(fs)(built, direction: .compose)
        #expect(fs.exists("/test/\(nfc).txt"))

        let result = makeSUT(fs)(composed, direction: .decompose)

        #expect(result.items[0].state == .decomposed)
        #expect(fs.exists(original))
        #expect(fs.exists("/test/\(nfc).txt") == false)
    }

    @Test func decomposesAFileThisAppNeverComposed() {
        // The whole point of bidirectionality: a file that's already NFC on disk
        // — the app never composed it — can still be decomposed.
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfc).txt")
        let built = plan(for: [URL(fileURLWithPath: "/test/\(nfc).txt")], in: fs)
        #expect(built.items[0].state == .composed)

        let result = makeSUT(fs)(built, direction: .decompose)

        #expect(result.items[0].state == .decomposed)
        #expect(fs.exists("/test/\(nfd).txt"))
        #expect(fs.exists("/test/\(nfc).txt") == false)
    }

    @Test func decomposeLeavesDecomposedAndNeutralItemsUntouched() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfd).txt")    // decomposed — not eligible to decompose
        fs.add("/test/report.txt")    // neutral (ASCII)
        let built = plan(for: [
            URL(fileURLWithPath: "/test/\(nfd).txt"),
            URL(fileURLWithPath: "/test/report.txt"),
        ], in: fs)

        let result = makeSUT(fs)(built, direction: .decompose)

        #expect(result.items[0].state == .decomposed)
        #expect(result.items[1].state == .neutral)
        #expect(fs.exists("/test/\(nfd).txt"))
        #expect(fs.exists("/test/report.txt"))
    }

    @Test func decomposingDirectoryRebasesNestedItemsBackOntoNFDParent() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")
        let built = plan(for: [URL(fileURLWithPath: dir)], in: fs)
        let composed = makeSUT(fs)(built, direction: .compose)
        #expect(fs.exists("/test/\(nfc)/\(nfc).txt"))

        let result = makeSUT(fs)(composed, direction: .decompose)

        #expect(result.failedCount == 0)
        #expect(fs.exists("/test/\(nfd)/\(nfd).txt"))
        #expect(fs.exists("/test/\(nfc)") == false)
    }

    @Test func reportsFinalProgressForRunsSmallerThanTheThrottleWindow() {
        // The interior throttle only fires every 64 items; without the final
        // tick a 3-item batch would never report at all (the counter UI would
        // sit at 0/3 for the whole run).
        let fs = InMemoryFileSystem()
        for index in 0..<3 { fs.add("/test/\(nfd)-\(index).txt") }
        let urls = (0..<3).map { URL(fileURLWithPath: "/test/\(nfd)-\($0).txt") }
        let built = plan(for: urls, in: fs)
        let ticks = TickBox()

        _ = makeSUT(fs)(built, direction: .compose) { ticks.append($0) }

        #expect(ticks.all == [3])
    }

    @Test func doesNotDuplicateProgressWhenCountLandsOnTheThrottleWindow() {
        let fs = InMemoryFileSystem()
        for index in 0..<128 { fs.add("/test/\(nfd)-\(index).txt") }
        let urls = (0..<128).map { URL(fileURLWithPath: "/test/\(nfd)-\($0).txt") }
        let built = plan(for: urls, in: fs)
        let ticks = TickBox()

        _ = makeSUT(fs)(built, direction: .compose) { ticks.append($0) }

        // Two interior ticks, and no redundant final one — 128 & 63 == 0.
        #expect(ticks.all == [64, 128])
    }

    /// Lock-boxed tick collector — `onProgress` is `@Sendable`, so it can't
    /// capture a mutable local directly.
    private final class TickBox: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Int] = []
        func append(_ value: Int) { lock.lock(); values.append(value); lock.unlock() }
        var all: [Int] { lock.lock(); defer { lock.unlock() }; return values }
    }

    /// Where the two spellings of a name are two names, every entry is found only under its exact name — so a run
    /// has to keep each item's place exact through its own renames: a folder composed first, then what is in it,
    /// then back again.
    @Test func keepsEveryPlaceExactWhereTheSpellingsAreKeptApart() {
        let fs = InMemoryFileSystem()
        fs.add("/nfs/box", isDirectory: true)
        fs.add("/nfs/box/\(nfd)-dir", isDirectory: true)
        fs.add("/nfs/box/\(nfd)-dir/\(nfd)-deep.txt")
        fs.add("/nfs/box/\(nfc)-linux.txt")
        fs.keepSpellingsApart(under: "/nfs")
        let built = plan(for: [URL(fileURLWithPath: "/nfs/box")], in: fs)
        #expect(built.scanFailures.isEmpty)
        #expect(built.items.count == 4)                           // the composed name is read too
        let folder = built.items.first { $0.isDirectory && $0.state == .decomposed }!
        let deep = built.items.first { !$0.isDirectory && $0.state == .decomposed }!

        // The folder first: what is in it has to follow to the folder's new, exact place.
        var result = makeSUT(fs)(built, itemIDs: [folder.id], direction: .compose)
        result = makeSUT(fs)(result, itemIDs: [deep.id], direction: .compose)
        #expect(result.failedCount == 0)
        #expect(fs.exists("/nfs/box/\(nfc)-dir/\(nfc)-deep.txt"))
        let moved = result.items.first { $0.id == deep.id }!
        #expect(moved.url.path.unicodeScalars.elementsEqual("/nfs/box/\(nfc)-dir/\(nfc)-deep.txt".unicodeScalars))

        // And all the way back.
        result = makeSUT(fs)(result, direction: .decompose)
        #expect(result.failedCount == 0)
        #expect(fs.exists("/nfs/box/\(nfd)-dir/\(nfd)-deep.txt"))
        #expect(fs.exists("/nfs/box/\(nfd)-linux.txt"))
    }

    /// A run in any order, however deep: a folder is renamed before what is in it, the folder above it last. Every item
    /// is found on the way, and ends where its folders' renames have taken it — the ones the run passed over too.
    @Test func aRunInAnyOrderLeavesEveryItemWhereItIs() {
        let fs = InMemoryFileSystem()
        let outer = "/test/\(nfd)-1", inner = "\(outer)/\(nfd)-2"
        for folder in [outer, inner] { fs.add(folder, isDirectory: true) }
        fs.add("\(inner)/\(nfd).txt")
        fs.add("\(inner)/plain.txt")
        fs.add("\(outer)/\(nfd)-beside.txt")
        let built = plan(for: [URL(fileURLWithPath: outer)], in: fs)
        func item(_ path: String) -> NormalizationItem { built.items.first { $0.url.path == path }! }
        let order = [inner, "\(inner)/\(nfd).txt", outer, "\(outer)/\(nfd)-beside.txt"].map { item($0).id }

        let result = makeSUT(fs)(built, itemIDs: order, direction: .compose)

        #expect(result.failedCount == 0)
        let paths = Set(result.items.map { Array($0.url.path.unicodeScalars) })
        #expect(paths == Set(["/test/\(nfc)-1", "/test/\(nfc)-1/\(nfc)-2", "/test/\(nfc)-1/\(nfc)-2/\(nfc).txt",
                              "/test/\(nfc)-1/\(nfc)-2/plain.txt", "/test/\(nfc)-1/\(nfc)-beside.txt"]
            .map { Array($0.unicodeScalars) }))
        #expect(result.items.allSatisfy { fs.exists($0.url.path) })
    }

    /// A name can start with a combining mark, which makes one character with the slash before it: it is in its folder
    /// all the same, and follows when the folder is renamed.
    @Test func aNameThatStartsWithACombiningMarkFollowsItsFolder() {
        let fs = InMemoryFileSystem()
        let dir = "/test/\(nfd)", mark = "\u{0301}a.txt"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(mark)")
        let built = plan(for: [URL(fileURLWithPath: dir)], in: fs)
        #expect(built.items.count == 2)

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.items.allSatisfy { fs.exists($0.url.path) })
        #expect(result.items.contains { $0.url.path.unicodeScalars.elementsEqual("/test/\(nfc)/\(mark)".unicodeScalars) })
    }

    /// A file handed over with the system's spelling of the way to it, and the folder it is in handed over too — stored
    /// under the other spelling: the file follows the folder.
    @Test func anItemHandedOverUnderTheOtherSpellingFollowsItsFolder() {
        let fs = InMemoryFileSystem()
        fs.add("/test/\(nfc)", isDirectory: true)
        fs.add("/test/\(nfc)/a.txt")
        let handedOver = URL(exactPath: "/test/\(nfd)/a.txt", isDirectory: false)
        let built = plan(for: [handedOver, URL(exactPath: "/test/\(nfc)", isDirectory: true)], in: fs)

        let result = makeSUT(fs)(built, direction: .decompose)

        #expect(result.failedCount == 0)
        #expect(fs.exists("/test/\(nfd)/a.txt"))
        #expect(result.items.allSatisfy { fs.exists($0.url.path) })
    }

    // MARK: - What a volume makes of a rename

    /// Where a rename from one spelling to the other might cost the file, no run asks for one, whichever way it is
    /// asked: every item stays where and as it is.
    @Test func whereARenameMightCostTheFileNothingIsRenamed() {
        let fs = InMemoryFileSystem()
        fs.add("/fuse/box", isDirectory: true)
        fs.add("/fuse/box/\(nfd)-dir", isDirectory: true)
        fs.add("/fuse/box/\(nfd)-dir/\(nfd)-deep.txt")
        fs.add("/fuse/box/\(nfc)-linux.txt")
        fs.declareUnsafeToRename(under: "/fuse")
        let built = plan(for: [URL(fileURLWithPath: "/fuse/box")], in: fs)
        #expect(built.items.filter(\.isLeftForSafety).count == 2)

        for direction in [NormalizationDirection.compose, .decompose] {
            #expect(makeSUT(fs)(built, direction: direction) == built)
            #expect(makeSUT(fs)(built, itemIDs: built.items.map(\.id), direction: direction) == built)
            for item in built.items {
                #expect(makeSUT(fs)(built, itemIDs: [item.id], direction: direction) == built)
            }
        }
        #expect(fs.renameCount == 0)
        #expect(fs.exists("/fuse/box/\(nfd)-dir/\(nfd)-deep.txt"))
        #expect(fs.exists("/fuse/box/\(nfc)-linux.txt"))
    }

    /// Where the two spellings are two names, a run reads back what it wrote. A name that still reads as it did isn't
    /// reported as converted: the item shows the name as it reads, and is offered nothing more — whichever way the run
    /// was asked for.
    @Test func aRunDoesNotReportWhatItCannotReadBack() {
        let fs = InMemoryFileSystem()
        fs.add("/nas/box", isDirectory: true)
        fs.add("/nas/box/\(nfc)-a.txt")
        fs.add("/nas/box/\(nfc)-b.txt")
        fs.add("/nas/box/plain.txt")
        fs.keepNamesInOwnForm(under: "/nas", declared: .spellingsApart)
        let built = plan(for: [URL(fileURLWithPath: "/nas/box")], in: fs)
        let names = built.items.filter { $0.state == .decomposed }       // every name reads decomposed there
        #expect(names.count == 2)

        let whole = makeSUT(fs)(built, direction: .compose)
        let one = makeSUT(fs)(built, itemIDs: [names[0].id], direction: .compose)
        let some = makeSUT(fs)(built, itemIDs: names.map(\.id), direction: .compose)

        for (result, found) in [(whole, 2), (one, 1), (some, 2)] {
            let left = result.items.filter(\.isLeftForSafety)
            #expect(left.count == found)
            #expect(left.allSatisfy { $0.state == .decomposed && $0.failure == nil })
            #expect(left.allSatisfy { $0.currentName.unicodeScalars.elementsEqual($0.decomposedName.unicodeScalars) })
            #expect(result.composableCount == 2 - found)
            #expect(result.decomposableCount == 0)
            #expect(result.failedCount == 0)
        }
        // Tried once for each, and not again: nothing is offered to a second run.
        #expect(fs.renameCount == 5)
        _ = makeSUT(fs)(whole, direction: .compose)
        #expect(fs.renameCount == 5)
    }

    /// The same the other way: a name decomposed on a volume that hands every name back composed is shown composed.
    @Test func aDecomposedNameThatStillReadsComposedIsNotReportedDecomposed() {
        let fs = InMemoryFileSystem()
        fs.add("/dav/box", isDirectory: true)
        fs.add("/dav/box/\(nfc).txt")
        fs.keepNamesInOwnForm(under: "/dav", declared: .spellingsApart, readingComposed: true)
        let built = plan(for: [URL(fileURLWithPath: "/dav/box")], in: fs)
        #expect(built.items.map(\.state) == [.composed, .neutral])

        let result = makeSUT(fs)(built, direction: .decompose)

        #expect(result.items[0].state == .composed)
        #expect(result.items[0].nameKeeping == .unsafeToRename)
        #expect(result.decomposableCount == 0)
        #expect(result.composableCount == 0)
    }

    /// Under the sandbox a file handed over alone comes without its folder: nothing can be read back, and the rename
    /// the volume answered for is reported.
    @Test func aNameWhoseFolderCannotBeListedIsTakenAsRenamed() {
        let fs = InMemoryFileSystem()
        fs.add("/nfs/\(nfd).txt")
        fs.keepSpellingsApart(under: "/nfs")
        fs.failListing(of: "/nfs")
        let built = plan(for: [URL(fileURLWithPath: "/nfs/\(nfd).txt")], in: fs)

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(fs.exists("/nfs/\(nfc).txt"))
        #expect(result.items[0].state == .composed)
        #expect(result.items[0].nameKeeping == .spellingsApart)
    }

    /// Where the volume's kind says it decides the form, a run takes its word: a name there reads as it did whatever
    /// is stored.
    @Test func aVolumeThatSaysHowItKeepsNamesIsNotReadBack() {
        let fs = InMemoryFileSystem()
        fs.add("/usb/box", isDirectory: true)
        fs.add("/usb/box/\(nfc).txt")
        fs.keepNamesInOwnForm(under: "/usb", declared: .composed)
        let built = plan(for: [URL(fileURLWithPath: "/usb/box")], in: fs)

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.items[0].state == .composed)
        #expect(result.items[0].nameKeeping == .composed)
    }

    /// A folder on such a volume may hold a name in both forms, one of them stored by another system. The volume
    /// hands over one of the two whichever is asked for, so neither is reported composed: both say the name is taken,
    /// in every kind of run, and nothing is renamed. The rest of the folder is composed as ever.
    @Test func aNameItsFolderHoldsTwiceIsNotReportedComposed() {
        let fs = InMemoryFileSystem()
        fs.add("/usb/box", isDirectory: true)
        fs.add("/usb/box/\(nfc).txt")
        fs.addTwin(ofEntryAt: "/usb/box/\(nfc).txt")
        fs.add("/usb/box/\(nfc)-alone.txt")
        fs.keepNamesInOwnForm(under: "/usb", declared: .composed)
        let built = plan(for: [URL(fileURLWithPath: "/usb/box")], in: fs)
        let twins = built.items.filter { $0.url.path == "/usb/box/\(nfc).txt" }
        let alone = built.items.first { $0.url.path == "/usb/box/\(nfc)-alone.txt" }!
        #expect(twins.count == 2)

        func check(_ result: NormalizationPlan, failed: [NormalizationItem], renames: Int) {
            for item in result.items {
                let fails = failed.contains { $0.id == item.id }
                #expect((item.failure?.cause == .nameIsTaken) == fails)
                if fails { #expect(item.state == .decomposed) }
            }
            #expect(fs.renameCount == renames)
        }
        check(makeSUT(fs)(built, itemIDs: [twins[1].id], direction: .compose), failed: [twins[1]], renames: 0)
        check(makeSUT(fs)(built, itemIDs: twins.map(\.id), direction: .compose), failed: twins, renames: 0)
        let whole = makeSUT(fs)(built, direction: .compose)
        check(whole, failed: twins, renames: 1)
        #expect(whole.items.first { $0.id == alone.id }?.state == .composed)
    }

    /// The same item listed twice — a file dropped together with the folder it is in — is one entry of its folder,
    /// and is composed.
    @Test func anItemListedTwiceIsNotTakenForTwo() {
        let fs = InMemoryFileSystem()
        fs.add("/usb/box", isDirectory: true)
        fs.add("/usb/box/\(nfc).txt")
        fs.keepNamesInOwnForm(under: "/usb", declared: .composed)
        let file = URL(fileURLWithPath: "/usb/box/\(nfc).txt")
        let built = plan(for: [file, URL(fileURLWithPath: "/usb/box")], in: fs)

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.failedCount == 0)
        #expect(result.items.filter { $0.state == .composed }.count == 2)
    }

    /// A file handed over alone comes without its folder, which then can't say whether the name is held twice: the
    /// file is composed as any other.
    @Test func aFolderThatCannotBeListedTellsNothingOfNamesHeldTwice() {
        let fs = InMemoryFileSystem()
        fs.add("/usb/\(nfc).txt")
        fs.keepNamesInOwnForm(under: "/usb", declared: .composed)
        let built = plan(for: [URL(fileURLWithPath: "/usb/\(nfc).txt")], in: fs)
        fs.failListing(of: "/usb")

        let result = makeSUT(fs)(built, direction: .compose)

        #expect(result.items[0].failure == nil)
        #expect(result.items[0].state == .composed)
    }

    /// A download at the end of a way too long for its mark is composed in the same run, once the folders on the way
    /// have shorter names — over as many rounds as that takes, and never tried again when nothing got shorter.
    @Test func whatALongWayKeptIsComposedOnceTheWayIsShorter() {
        let fs = InMemoryFileSystem()
        var folder = "/t"
        for depth in 1...4 {
            folder += "/\(depth)\(nfd)"
            fs.add(folder, isDirectory: true)
        }
        fs.add(folder + "/\(nfd).txt")
        let built = plan(for: [URL(fileURLWithPath: "/t/1\(nfd)")], in: fs)

        fs.longestWayToAMark = 10
        let kept = makeSUT(fs)(built, direction: .compose)
        #expect(kept.failedCount == 5 && fs.askedRenameCount == 5)

        fs.longestWayToAMark = 60
        let result = makeSUT(fs)(kept, direction: .compose)

        #expect(result.items.allSatisfy { $0.state == .composed && $0.failure == nil })
        #expect(fs.exists("/t/1\(nfc)/2\(nfc)/3\(nfc)/4\(nfc)/\(nfc).txt"))
        #expect(result.items.allSatisfy { fs.exists($0.url.path) })
        // Five in the first round, of which the file and two folders were kept; those three; and the file alone.
        #expect(fs.askedRenameCount == 5 + 5 + 3 + 1)
    }

    @Test func flipsBackAndForthInPlace() {
        let fs = InMemoryFileSystem()
        let original = "/test/\(nfd).txt"
        fs.add(original)
        let built = plan(for: [URL(fileURLWithPath: original)], in: fs)

        let composed = makeSUT(fs)(built, direction: .compose)
        let back = makeSUT(fs)(composed, direction: .decompose)
        let again = makeSUT(fs)(back, direction: .compose)

        #expect(again.items[0].state == .composed)
        #expect(fs.exists("/test/\(nfc).txt"))
        #expect(fs.exists(original) == false)
    }
}
