import Domain
import Fakes
import Foundation
import Testing

/// One pass over a watched folder — children only, never the folder itself.
struct ScanWatchedFolderUseCaseTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    /// A pass after another keeps the identities of the files the last one listed — the one it composed too — and
    /// gives only what is new a new one.
    @Test func aPassKeepsTheIdentitiesOfTheFilesTheLastOneListed() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/a.txt")
        fs.add("\(root)/\(nfd).txt")
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)
        let first = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: nil, askedFor: false)
        #expect(first.convertedItems.count == 1)

        fs.add("\(root)/b.txt")
        let second = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: first.plan, askedFor: false)

        let ids = Dictionary(uniqueKeysWithValues: second.plan.items.map { ($0.normalizedName, $0.id) })
        #expect(ids.count == 3)
        for item in first.plan.items {
            #expect(ids[item.normalizedName] == item.id)
        }
        #expect(Set(second.plan.items.map(\.id)).count == 3)
    }

    @Test func composesChildrenButNeverTheWatchedFolderItself() {
        let fs = InMemoryFileSystem()
        let root = "/watch/\(nfd)dir"          // the watched folder itself is NFD
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd)-a.txt")
        fs.add("\(root)/sub", isDirectory: true)
        fs.add("\(root)/sub/\(nfd)-b.txt")

        let outcome = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)(URL(fileURLWithPath: root),
                                                               recursesIntoSubfolders: true, after: nil, askedFor: false)

        #expect(outcome.attemptedCount == 2)
        #expect(outcome.convertedItems.count == 2)
        #expect(outcome.failedItems.isEmpty)
        #expect(fs.exists(root))                       // root kept its NFD name
        #expect(fs.exists("\(root)/\(nfc)-a.txt"))
        #expect(fs.exists("\(root)/sub/\(nfc)-b.txt"))
    }

    /// With its subfolders, a watched folder leaves alone what the file manager hides by the flag — at the top and
    /// below it alike — and composes what is visible.
    @Test func leavesFlagHiddenEntriesAloneAtEveryDepth() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd)-top.txt", hasHiddenFlag: true)
        fs.add("\(root)/sub", isDirectory: true)
        fs.add("\(root)/sub/\(nfd)-deep.txt", hasHiddenFlag: true)
        fs.add("\(root)/sub/\(nfd)-shown.txt")

        let outcome = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)(URL(fileURLWithPath: root),
                                                               recursesIntoSubfolders: true, after: nil, askedFor: false)

        #expect(outcome.attemptedCount == 1)
        #expect(fs.exists("\(root)/\(nfd)-top.txt"))
        #expect(fs.exists("\(root)/sub/\(nfd)-deep.txt"))
        #expect(fs.exists("\(root)/sub/\(nfc)-shown.txt"))
    }

    @Test func nonRecursiveRenamesDirectChildrenOnly() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd)sub", isDirectory: true)
        fs.add("\(root)/\(nfd)sub/\(nfd).txt")

        let outcome = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)(URL(fileURLWithPath: root),
                                                               recursesIntoSubfolders: false, after: nil, askedFor: false)

        // The subfolder's own name converts; its contents stay untouched.
        #expect(outcome.attemptedCount == 1)
        #expect(fs.exists("\(root)/\(nfc)sub/\(nfd).txt"))
    }

    @Test func convergesToSilenceOnSecondRun() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        let url = URL(fileURLWithPath: root)
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)

        let first = scan(url, recursesIntoSubfolders: true, after: nil, askedFor: false)
        #expect(first.attemptedCount == 1)

        // The rescan our own rename triggers: nothing eligible, no report.
        let second = scan(url, recursesIntoSubfolders: true, after: nil, askedFor: false)
        #expect(second.attemptedCount == 0)
        #expect(second.convertedItems.isEmpty)
        #expect(second.plan.items.count == 1)          // still listed, now composed
        #expect(second.plan.items[0].state == .composed)
    }

    @Test func keepsFailedItemsRetryable() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        fs.failRename(of: "\(root)/\(nfd).txt")

        let outcome = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)(URL(fileURLWithPath: root),
                                                               recursesIntoSubfolders: true, after: nil, askedFor: false)

        #expect(outcome.attemptedCount == 1)
        #expect(outcome.convertedItems.isEmpty)
        #expect(outcome.failedItems.count == 1)
        #expect(outcome.failedItems[0].failure == FileFailure.fake(.fileWriteNoPermission))
        #expect(outcome.result.failedCount == 1)
        // Still decomposed on disk — the next scan retries it.
        #expect(fs.exists("\(root)/\(nfd).txt"))
    }

    /// On a volume known to decide the form of a name itself — one that stores names composed (FAT, exFAT, an SMB
    /// share) or decomposed (Mac OS Extended) — a pass renames nothing: every name there reads decomposed whatever is
    /// stored. It says how the folder's volume keeps names.
    @Test(arguments: [NameKeeping.composed, .decomposed])
    func leavesNamesAloneOnAVolumeThatDecidesTheForm(_ keeping: NameKeeping) {
        let fs = InMemoryFileSystem()
        let root = "/usb/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfc)-a.txt")
        fs.add("\(root)/sub", isDirectory: true)
        fs.add("\(root)/sub/\(nfc)-b.txt")
        fs.keepNamesInOwnForm(under: "/usb", declared: keeping)
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)

        let first = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: nil, askedFor: false)
        let second = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: first.plan, askedFor: false)

        for outcome in [first, second] {
            #expect(outcome.attemptedCount == 0)
            #expect(outcome.convertedItems.isEmpty)
            #expect(outcome.failedItems.isEmpty)
            #expect(outcome.nameKeeping == keeping)
            #expect(outcome.plan.items.filter(\.formIsUnreadable).count == (keeping == .composed ? 2 : 0))
            #expect(outcome.plan.items.filter(\.staysDecomposed).count == (keeping == .decomposed ? 2 : 0))
        }
        #expect(fs.renameCount == 0)
    }

    /// Where the two spellings of a name are two names (an NFS share), a pass leaves decomposed names as they are —
    /// composed, they would be out of the system's reach — and reads every entry under its exact name, the composed ones
    /// too. It says how the folder's volume keeps names.
    @Test func leavesNamesAloneWhereTheSpellingsAreKeptApart() {
        let fs = InMemoryFileSystem()
        let root = "/nfs/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd)-mac.txt")
        fs.add("\(root)/\(nfc)-linux.txt")
        fs.add("\(root)/\(nfc)-dir", isDirectory: true)
        fs.add("\(root)/\(nfc)-dir/\(nfd)-deep.txt")
        fs.keepSpellingsApart(under: "/nfs")
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)

        let first = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: nil, askedFor: false)
        let second = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: first.plan, askedFor: false)

        for outcome in [first, second] {
            #expect(outcome.attemptedCount == 0)
            #expect(outcome.convertedItems.isEmpty)
            #expect(outcome.nameKeeping == .spellingsApart)
            #expect(outcome.plan.scanFailures.isEmpty)             // nothing went unread
            #expect(outcome.plan.items.count == 4)
            #expect(outcome.plan.items.filter { $0.state == .decomposed }.count == 2)
            #expect(outcome.plan.items.filter { $0.state == .composed }.count == 2)
        }
        #expect(first.plan.items.map(\.id) == second.plan.items.map(\.id))
        #expect(fs.renameCount == 0)
        #expect(fs.exists("\(root)/\(nfd)-mac.txt"))
    }

    /// An empty folder on such a volume says so too — the folder's own volume is asked, not only its children's.
    @Test func anEmptyFolderOnSuchAVolumeSaysSo() {
        let fs = InMemoryFileSystem()
        fs.add("/usb/box", isDirectory: true)
        fs.keepNamesInOwnForm(under: "/usb", declared: .composed)

        let outcome = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)(
            URL(fileURLWithPath: "/usb/box"), recursesIntoSubfolders: true, after: nil, askedFor: false)

        #expect(outcome.nameKeeping == .composed)
        #expect(outcome.plan.items.isEmpty)
    }

    /// Where a rename might cost the file a pass renames nothing, whatever arrives, and says so of the folder.
    @Test func leavesNamesAloneWhereARenameMightCostTheFile() {
        let fs = InMemoryFileSystem()
        let root = "/fuse/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd)-top.txt")
        fs.add("\(root)/sub", isDirectory: true)
        fs.add("\(root)/sub/\(nfd)-deep.txt")
        fs.declareUnsafeToRename(under: "/fuse")
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)

        let first = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: nil, askedFor: false)
        fs.add("\(root)/\(nfd)-new.txt")
        let second = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: first.plan, askedFor: false)

        for (outcome, left) in [(first, 2), (second, 3)] {
            #expect(outcome.attemptedCount == 0)
            #expect(outcome.convertedItems.isEmpty)
            #expect(outcome.failedItems.isEmpty)
            #expect(outcome.nameKeeping == .unsafeToRename)
            #expect(outcome.plan.items.filter(\.isLeftForSafety).count == left)
        }
        #expect(fs.renameCount == 0)
        #expect(fs.exists("\(root)/\(nfd)-new.txt"))
    }

    /// On an ordinary volume the composed names are composed, and reported, and the next pass has nothing to do.
    @Test func anOrdinaryVolumesNamesAreComposedOnce() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd)-a.txt")
        fs.add("\(root)/\(nfd)dir", isDirectory: true)
        fs.add("\(root)/\(nfd)dir/\(nfd)-b.txt")
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)

        let first = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: nil, askedFor: false)
        let second = scan(URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: first.plan, askedFor: false)

        #expect(first.attemptedCount == 3)
        #expect(first.convertedItems.count == 3)
        #expect(first.nameKeeping == .asWritten)
        #expect(first.plan.items.allSatisfy { $0.nameKeeping == .asWritten })
        #expect(fs.exists("\(root)/\(nfc)dir/\(nfc)-b.txt"))
        #expect(second.attemptedCount == 0)
        #expect(fs.renameCount == 3)
    }

    @Test func reportsUnreadableFolderAsScanFailure() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.failListing(of: root)

        let outcome = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)(URL(fileURLWithPath: root),
                                                               recursesIntoSubfolders: true, after: nil, askedFor: false)

        #expect(outcome.attemptedCount == 0)
        #expect(outcome.plan.items.isEmpty)
        #expect(outcome.plan.scanFailures.count == 1)
        #expect(outcome.plan.scanFailures[0].path == root)
    }

    /// A locked file fails in every pass a change in the folder makes, and is told once; another reason is told again,
    /// and so is every one in a pass the user asks for.
    @Test func aFailureIsToldOnceUntilTheUserAsks() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        fs.failRename(of: "\(root)/\(nfd).txt")
        let url = URL(fileURLWithPath: root)
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)

        let first = scan(url, recursesIntoSubfolders: true, after: nil, askedFor: false)
        #expect(first.hasNews && first.failedItems.count == 1)

        let second = scan(url, recursesIntoSubfolders: true, after: first.plan, askedFor: false)
        #expect(second.attemptedCount == 1)                    // it may be unlocked by now
        #expect(!second.hasNews)
        #expect(second.plan.items[0].failure == .fake(.fileWriteNoPermission))     // the row still says so

        let asked = scan(url, recursesIntoSubfolders: true, after: second.plan, askedFor: true)
        #expect(asked.hasNews && asked.failedItems.count == 1)

        fs.failRename(of: "\(root)/\(nfd).txt", with: .fake(.fileWriteOutOfSpace))
        let other = scan(url, recursesIntoSubfolders: true, after: asked.plan, askedFor: false)
        #expect(other.failedItems.map(\.failure) == [.fake(.fileWriteOutOfSpace)])
    }

    /// A rename that is made and taken back is a change in the folder, and every change makes a pass: it isn't made
    /// again until the user asks.
    @Test func aRenameThatIsTakenBackIsNotMadeAgainByItself() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        let taken = FileFailure.fake(.fileWriteNoPermission).comingTo(.losesDownloadMark)
        fs.failRename(of: "\(root)/\(nfd).txt", with: taken)
        let url = URL(fileURLWithPath: root)
        let scan = ScanWatchedFolderUseCase(fileSystem: fs, newID: SequentialIDs().source)

        var last = scan(url, recursesIntoSubfolders: true, after: nil, askedFor: false)
        #expect(last.failedItems.map(\.failure) == [taken])
        for _ in 0..<3 {
            last = scan(url, recursesIntoSubfolders: true, after: last.plan, askedFor: false)
            #expect(last.attemptedCount == 0 && !last.hasNews)
            #expect(last.plan.items.map(\.failure) == [taken])
        }
        #expect(fs.askedRenameCount == 1)

        last = scan(url, recursesIntoSubfolders: true, after: last.plan, askedFor: true)
        #expect(fs.askedRenameCount == 2 && last.hasNews)
    }

    /// The folder went somewhere else in the middle of a pass: that isn't each file's failure.
    @Test func aFolderThatWentAwayMeanwhileIsNoFailureOfItsFiles() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        let leaving = Leaving(fs, root)

        let outcome = ScanWatchedFolderUseCase(fileSystem: leaving, newID: SequentialIDs().source)(
            URL(fileURLWithPath: root), recursesIntoSubfolders: true, after: nil, askedFor: true)

        #expect(outcome.attemptedCount == 1)
        #expect(!outcome.hasNews)
    }

    /// A folder that is gone when the first rename in it is asked for.
    private struct Leaving: FileSystemGateway {
        let fileSystem: InMemoryFileSystem
        let root: String

        init(_ fileSystem: InMemoryFileSystem, _ root: String) {
            self.fileSystem = fileSystem
            self.root = root
        }

        func rawEntry(at url: URL) throws(FileFailure) -> RawEntry { try fileSystem.rawEntry(at: url) }
        func rawEntries(inDirectory url: URL) throws(FileFailure) -> [RawEntry] {
            try fileSystem.rawEntries(inDirectory: url)
        }
        func rename(_ currentName: String, in folder: URL, to newName: String) throws(FileFailure) {
            fileSystem.remove(root)
            try fileSystem.rename(currentName, in: folder, to: newName)
        }
        func isSameItem(_ one: URL, _ other: URL) -> Bool { fileSystem.isSameItem(one, other) }
        func isInside(_ place: URL, folder: URL) -> Bool { fileSystem.isInside(place, folder: folder) }
        func endRenames() { fileSystem.endRenames() }
    }
}
