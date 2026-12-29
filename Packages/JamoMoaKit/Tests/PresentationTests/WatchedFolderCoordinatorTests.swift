import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// Captures what would have become a Notification Center banner.
@MainActor
final class NotifySpy {
    private(set) var results: [ConversionResult] = []
    private(set) var folderNames: [String] = []

    func record(_ result: ConversionResult, _ folderName: String) {
        results.append(result)
        folderNames.append(folderName)
    }
}

/// The engine's orchestration: watches, scans on events, stays silent on
/// convergence, keeps access while a folder is open. The pass itself and the
/// list's rules are the Domain's (``ScanWatchedFolderUseCaseTests``,
/// ``WatchedFoldersTests``).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct WatchedFolderCoordinatorTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }
    private nonisolated static let moment = Date(timeIntervalSince1970: 1_000)

    private struct SUT {
        let coordinator: WatchedFolderCoordinator
        let spy: NotifySpy
        let store: InMemoryWatchedFolderStore
        let access: FakeScopedAccess
    }

    private func makeSUT(
        fs: InMemoryFileSystem,
        events: FakeFolderEventSource = FakeFolderEventSource(),
        bookmarks: FakeBookmarks = FakeBookmarks(),
        store: InMemoryWatchedFolderStore = InMemoryWatchedFolderStore(),
        access: FakeScopedAccess = FakeScopedAccess(),
        copier: InMemoryCopier? = nil
    ) -> SUT {
        let spy = NotifySpy()
        let ids = SequentialIDs()
        let coordinator = WatchedFolderCoordinator(
            library: WatchedFolders(store: store, bookmarks: bookmarks, access: access, events: events,
                                    newID: ids.source),
            scan: ScanWatchedFolderUseCase(fileSystem: fs, newID: ids.source),
            copy: CopyIntoFolderUseCase(fileSystem: fs, copier: copier ?? InMemoryCopier(fileSystem: fs)),
            now: { Self.moment },
            newID: ids.source,
            notify: { result, folderName in spy.record(result, folderName) }
        )
        return SUT(coordinator: coordinator, spy: spy, store: store, access: access)
    }

    /// Lets the MainActor task hops (event → opening → rescan) and the scan chain
    /// run to completion. Yield-based, not timing-based, so it's deterministic.
    private func settle(_ coordinator: WatchedFolderCoordinator, _ id: UUID) async {
        for _ in 0..<20 { await Task.yield() }
        while let task = coordinator.openings[id] { await task.value }
        while let task = coordinator.scanTasks[id] {
            await task.value
            for _ in 0..<20 { await Task.yield() }
        }
    }

    @Test func addFolderWatchesAndComposesWhatIsAlreadyThere() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)
        sut.coordinator.start()

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))
        #expect(id != nil)
        await settle(sut.coordinator, id!)

        #expect(sut.coordinator.status(of: id!) == .watching)
        #expect(events.activeCount == 1)
        #expect(fs.exists("\(root)/\(nfc).txt"))
        #expect(sut.coordinator.latestPlans[id!]?.items.count == 1)
        #expect(sut.spy.results.count == 1)
        #expect(sut.spy.results[0].convertedCount == 1)
        #expect(sut.spy.folderNames[0] == "box")
        // The feed's line carries the injected clock's time.
        #expect(sut.coordinator.activity[id!]?.first?.date == Self.moment)
    }

    /// Scanning a folder again keeps each file's identity — the table's rows aren't remade, and the selection
    /// doesn't come undone, with every event.
    @Test func aRescanKeepsEachFilesIdentity() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/a.txt")
        fs.add("\(root)/\(nfd).txt")
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        let first = sut.coordinator.latestPlans[id]?.items ?? []

        fs.add("\(root)/b.txt")
        events.fire(.contentsChanged)
        await settle(sut.coordinator, id)
        let second = sut.coordinator.latestPlans[id]?.items ?? []

        #expect(first.count == 2)
        #expect(second.count == 3)
        for row in first {
            // The composed file too — its name changed form, it is the same file.
            #expect(second.first { $0.url.path == row.url.path }?.id == row.id)
        }
        #expect(Set(second.map(\.id)).count == 3)
    }

    /// The kept list can't be read: the window starts empty, and a folder added now works for this session without
    /// being written over what is kept.
    @Test func aFolderAddedOverAnUnreadableListIsNotWrittenOverIt() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        let store = InMemoryWatchedFolderStore()
        store.holdUnreadableList()
        let sut = makeSUT(fs: fs, store: store)
        #expect(sut.coordinator.folders.isEmpty)
        #expect(sut.coordinator.warnsListIsNotKept)          // the window says so, for the whole run

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))
        #expect(id != nil)
        await settle(sut.coordinator, id!)

        #expect(sut.coordinator.folders.map(\.id) == [id!])
        #expect(sut.coordinator.status(of: id!) == .watching)
        #expect(store.saveCount == 0)
        #expect(store.holdsUnreadableList)
        #expect(sut.coordinator.warnsListIsNotKept)
    }

    /// The settings were reset beneath the running app: the folders that are no longer kept are let go, the watch and
    /// the access with them, and a folder added next is kept alone — the old list doesn't come back with it.
    @Test func aRereadListGoesOnFromWhatIsKeptNow() async {
        let fs = InMemoryFileSystem()
        for folder in ["/watch/old", "/watch/new"] { fs.add(folder, isDirectory: true) }
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)
        sut.coordinator.start()
        let old = sut.coordinator.addFolder(at: URL(fileURLWithPath: "/watch/old"))!
        await settle(sut.coordinator, old)
        #expect(events.activeCount == 1 && sut.access.heldPaths == ["/watch/old"])

        sut.store.save([])                                   // the reset
        sut.coordinator.rereadList()
        #expect(sut.coordinator.folders.isEmpty)
        #expect(sut.coordinator.latestPlans.isEmpty)
        #expect(events.activeCount == 0 && sut.access.heldPaths.isEmpty)

        let new = sut.coordinator.addFolder(at: URL(fileURLWithPath: "/watch/new"))!
        await settle(sut.coordinator, new)
        #expect((try? sut.store.load())?.map(\.lastKnownPath) == ["/watch/new"])
    }

    /// Reading the list again takes up a folder that is new in it, leaves one that is as it was alone, and changes
    /// nothing when what is kept can't be read.
    @Test func aRereadListTakesUpNewFoldersAndKeepsTheRest() async {
        let fs = InMemoryFileSystem()
        for folder in ["/watch/a", "/watch/b"] { fs.add(folder, isDirectory: true) }
        let events = FakeFolderEventSource()
        let kept = ["/watch/a", "/watch/b"].map {
            WatchedFolder(id: UUID(), bookmarkData: Data($0.utf8), lastKnownPath: $0)
        }
        let sut = makeSUT(fs: fs, events: events, store: InMemoryWatchedFolderStore([kept[0]]))
        sut.coordinator.start()
        await settle(sut.coordinator, kept[0].id)

        sut.store.save(kept)
        sut.coordinator.rereadList()
        await settle(sut.coordinator, kept[1].id)
        #expect(sut.coordinator.folders.map(\.id) == kept.map(\.id))
        #expect(sut.access.heldPaths == ["/watch/a", "/watch/b"])      // the first one's was never given back
        #expect(events.activeCount == 2)

        sut.store.holdUnreadableList()
        sut.coordinator.rereadList()
        #expect(sut.coordinator.folders.map(\.id) == kept.map(\.id))
        #expect(events.activeCount == 2)
    }

    /// A list that reads — empty or not — warns of nothing.
    @Test func aReadableListWarnsOfNothing() {
        let fs = InMemoryFileSystem()
        #expect(!makeSUT(fs: fs).coordinator.warnsListIsNotKept)
        let kept = WatchedFolder(id: UUID(), bookmarkData: Data("/watch/box".utf8), lastKnownPath: "/watch/box")
        #expect(!makeSUT(fs: fs, store: InMemoryWatchedFolderStore([kept])).coordinator.warnsListIsNotKept)
    }

    /// Folders of the kept list that couldn't be read beside the rest are counted for the window — at the start, and
    /// again when the list is read again.
    @Test func foldersThatCouldntBeReadAreToldByCount() {
        let fs = InMemoryFileSystem()
        let kept = WatchedFolder(id: UUID(), bookmarkData: Data("/watch/box".utf8), lastKnownPath: "/watch/box")
        let store = InMemoryWatchedFolderStore([kept])
        store.holdUnreadableFolders(2)
        let sut = makeSUT(fs: fs, store: store)
        #expect(sut.coordinator.unreadableFolderCount == 2)
        #expect(sut.coordinator.folders.map(\.id) == [kept.id])
        #expect(!sut.coordinator.warnsListIsNotKept)

        store.holdUnreadableFolders(0)
        sut.coordinator.rereadList()
        #expect(sut.coordinator.unreadableFolderCount == 0)
    }

    /// The system starts no watch on a folder that opened: the window says so instead of "watching", the folder can
    /// still be scanned and takes drops, and trying again asks for the watch — and scans, for what changed meanwhile.
    @Test func aFolderWithNoWatchSaysSoAndCanBeTriedAgain() async {
        let fs = InMemoryFileSystem()
        fs.add("/watch/box", isDirectory: true)
        let events = FakeFolderEventSource()
        events.failsToStart = true
        let sut = makeSUT(fs: fs, events: events)
        sut.coordinator.start()
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: "/watch/box"))!
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.status(of: id) == .notFollowed)
        #expect(events.activeCount == 0)
        #expect(!sut.coordinator.hasLiveWatch)
        #expect(sut.coordinator.canRescan(id) && sut.coordinator.acceptsDrops(into: id))
        #expect(sut.coordinator.canReopen(id))
        #expect(sut.access.heldPaths == ["/watch/box"])

        // Still none: it stays as it is, and its access is the one it had.
        sut.coordinator.reopen(id)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.status(of: id) == .notFollowed)
        #expect(sut.access.heldPaths == ["/watch/box"])

        // What arrived meanwhile is composed by the scan that comes with the watch.
        fs.add("/watch/box/\(nfd).txt")
        events.failsToStart = false
        sut.coordinator.reopen(id)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.status(of: id) == .watching)
        #expect(events.activeCount == 1)
        #expect(!sut.coordinator.canReopen(id))
        #expect(fs.exists("/watch/box/\(nfc).txt"))

        // Turned off and on again with no watch to be had, it says so again; turned off, it is only paused.
        events.failsToStart = true
        sut.coordinator.setEnabled(false, for: id)
        #expect(sut.coordinator.status(of: id) == .paused)
        sut.coordinator.setEnabled(true, for: id)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.status(of: id) == .notFollowed)
    }

    /// A folder that can't be added is told — its name and the system's words — and nothing is listed or kept; the
    /// user's dismissal clears it, and a folder that is added tells nothing.
    @Test func aFolderThatCantBeAddedIsTold() async {
        let fs = InMemoryFileSystem()
        let nfdName = "\(nfd) box"
        fs.add("/watch/\(nfdName)", isDirectory: true)
        let bookmarks = FakeBookmarks()
        bookmarks.failsMaking = true
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(fs: fs, bookmarks: bookmarks, store: store)

        #expect(sut.coordinator.addFolder(at: URL(fileURLWithPath: "/watch/\(nfdName)")) == nil)

        #expect(sut.coordinator.addFailure?.folderName.unicodeScalars.elementsEqual("\(nfc) box".unicodeScalars) == true)
        #expect(sut.coordinator.addFailure?.reason.systemText == FileFailure.fake(.fileReadNoPermission).systemText)
        #expect(sut.coordinator.folders.isEmpty)
        #expect(store.saveCount == 0)

        sut.coordinator.dismissAddFailure()
        #expect(sut.coordinator.addFailure == nil)
        bookmarks.failsMaking = false
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: "/watch/\(nfdName)"))
        #expect(id != nil)
        await settle(sut.coordinator, id!)
        #expect(sut.coordinator.addFailure == nil)
    }

    /// A folder on a volume that decides the form of a name itself (FAT, exFAT, an SMB share — or Mac OS Extended):
    /// followed, shown as such, and nothing in it is renamed or announced — however many events come.
    @Test(arguments: [NameKeeping.composed, .decomposed])
    func aFolderOnAVolumeDecidingTheFormIsFollowedButNotComposed(_ keeping: NameKeeping) async {
        let fs = InMemoryFileSystem()
        let root = "/usb/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/sub", isDirectory: true)
        fs.add("\(root)/sub/\(nfc).txt")
        fs.keepNamesInOwnForm(under: "/usb", declared: keeping)
        let kept: KeptForm = keeping == .composed ? .storedComposed : .storedDecomposed
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        for _ in 0..<3 {
            events.fire(.contentsChanged)
            await settle(sut.coordinator, id)
        }

        #expect(sut.coordinator.status(of: id) == .volumeKeepsNames(kept))
        #expect(fs.renameCount == 0)
        #expect(sut.spy.results.isEmpty)
        #expect(sut.coordinator.activity[id] == nil)
        #expect(sut.coordinator.latestPlans[id]?.keptForms == [kept])
        // Still followed: the list takes a new file, drops are taken in, a rescan can be asked for.
        #expect(sut.coordinator.acceptsDrops(into: id))
        #expect(sut.coordinator.canRescan(id))
        #expect(!sut.coordinator.hasLiveWatch)              // nothing here is being composed
        fs.add("\(root)/new.txt")
        events.fire(.contentsChanged)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.latestPlans[id]?.items.count == 3)
    }

    /// A folder where the two spellings of a name are two names (an NFS share): followed, shown as such, and no
    /// name in it is composed — the file would no longer open on this Mac — whatever arrives.
    @Test func aFolderWhereTheSpellingsAreKeptApartIsFollowedButNotComposed() async {
        let fs = InMemoryFileSystem()
        let root = "/nfs/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd)-mac.txt")
        fs.add("\(root)/\(nfc)-linux.txt")
        fs.keepSpellingsApart(under: "/nfs")
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        fs.add("\(root)/\(nfd)-new.txt")
        events.fire(.contentsChanged)
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.status(of: id) == .volumeKeepsNames(.spellingsApart))
        #expect(fs.renameCount == 0)
        #expect(sut.spy.results.isEmpty)
        #expect(sut.coordinator.activity[id] == nil)
        #expect(sut.coordinator.latestPlans[id]?.items.count == 3)          // the composed name is listed too
        #expect(sut.coordinator.latestPlans[id]?.scanFailures.isEmpty == true)
        #expect(sut.coordinator.latestPlans[id]?.keptForms == [.spellingsApart])
        #expect(!sut.coordinator.hasLiveWatch)
    }

    /// A folder where a rename might cost the file: followed, shown as such for as long as it is, and no name in it
    /// is composed — nothing is announced, and no event tries again.
    @Test func aFolderWhereARenameMightCostTheFileIsFollowedButNotComposed() async {
        let fs = InMemoryFileSystem()
        let root = "/fuse/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        fs.declareUnsafeToRename(under: "/fuse")
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        for _ in 0..<3 {
            events.fire(.contentsChanged)
            await settle(sut.coordinator, id)
        }

        #expect(fs.renameCount == 0)
        #expect(fs.exists("\(root)/\(nfd).txt"))
        #expect(sut.spy.results.isEmpty)
        #expect(sut.coordinator.activity[id] == nil)
        #expect(sut.coordinator.status(of: id) == .volumeKeepsNames(.unsafeToRename))
        #expect(sut.coordinator.volumeNotice(of: id) == .unsafeToRename)
        #expect(sut.coordinator.latestPlans[id]?.keptForms == [.unsafeToRename])

        sut.coordinator.setEnabled(false, for: id)
        #expect(sut.coordinator.volumeNotice(of: id) == nil)
    }

    /// The status is the last pass's: a folder that composes its names is watching, whatever was shown before.
    @Test func anOrdinaryFolderIsWatching() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        let sut = makeSUT(fs: fs)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.status(of: id) == .watching)
        #expect(sut.coordinator.hasLiveWatch)
        #expect(sut.spy.results.count == 1)
    }

    @Test func eventTriggersRescanAndConvergedRescanStaysSilent() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        #expect(sut.spy.results.isEmpty)                   // empty folder: silent

        // A file "lands" in the folder → event → auto-compose + one banner.
        fs.add("\(root)/\(nfd).txt")
        events.fire(.contentsChanged)
        await settle(sut.coordinator, id)
        #expect(fs.exists("\(root)/\(nfc).txt"))
        #expect(sut.spy.results.count == 1)

        // The echo of our own rename (or any no-op event): still silent.
        events.fire(.contentsChanged)
        await settle(sut.coordinator, id)
        #expect(sut.spy.results.count == 1)
    }

    @Test func disablingStopsTheWatchButKeepsTheSnapshot() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/plain.txt")
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        #expect(sut.access.heldPaths == [root])
        #expect(sut.coordinator.acceptsDrops(into: id))
        #expect(sut.coordinator.canRescan(id) && sut.coordinator.canChangeSubfolders(id))

        sut.coordinator.setEnabled(false, for: id)
        #expect(sut.coordinator.status(of: id) == .paused)
        #expect(!sut.coordinator.acceptsDrops(into: id))    // a paused folder takes no drops,
        #expect(!sut.coordinator.canRescan(id))             // isn't scanned on request
        #expect(!sut.coordinator.canChangeSubfolders(id))   // and keeps its subfolder choice,
        sut.coordinator.setRecursesIntoSubfolders(false, for: id)
        #expect(sut.coordinator.folder(id)?.recursesIntoSubfolders == true)   // even when asked to change it
        #expect(events.activeCount == 0)
        #expect(sut.access.heldPaths.isEmpty)               // access given back
        #expect(sut.coordinator.latestPlans[id] != nil)    // viewer keeps last snapshot

        // Events after disable do nothing — the observation is dead.
        fs.add("\(root)/\(nfd).txt")
        events.fire(.contentsChanged)
        await settle(sut.coordinator, id)
        #expect(fs.exists("\(root)/\(nfd).txt"))
        #expect(sut.spy.results.isEmpty)

        // Re-enabling picks the backlog right up.
        sut.coordinator.setEnabled(true, for: id)
        await settle(sut.coordinator, id)
        #expect(fs.exists("\(root)/\(nfc).txt"))
        #expect(sut.spy.results.count == 1)
    }

    @Test func unresolvableBookmarkMarksTheFolderBroken() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        let bookmarks = FakeBookmarks()
        let store = InMemoryWatchedFolderStore()

        let first = makeSUT(fs: fs, bookmarks: bookmarks, store: store)
        let id = first.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(first.coordinator, id)

        // Next launch: the folder is gone (resolution fails).
        bookmarks.failsResolution = true
        let second = makeSUT(fs: fs, bookmarks: bookmarks, store: store)
        second.coordinator.start()
        await settle(second.coordinator, id)
        #expect(second.coordinator.status(of: id) == .broken)
        #expect(second.coordinator.brokenFolderIDs.contains(id))
        #expect(!second.coordinator.acceptsDrops(into: id))  // nor does a broken one,
        #expect(!second.coordinator.canRescan(id))           // nor is it scanned —
        #expect(second.coordinator.canChangeSubfolders(id))  // but it is still turned on, so the choice stays open
        #expect(second.spy.results.isEmpty)
    }

    /// Its server or disk was connected in the meantime: asked for again, the folder is opened and scanned.
    @Test func aFolderThatCouldNotBeOpenedOpensOnRequest() async {
        let fs = InMemoryFileSystem()
        let folder = WatchedFolder(id: UUID(), bookmarkData: Data("/nas/far".utf8), lastKnownPath: "/nas/far")
        fs.add("/nas/far", isDirectory: true)
        fs.add("/nas/far/\(nfd).txt")
        let bookmarks = FakeBookmarks()
        bookmarks.failsResolution = true
        let sut = makeSUT(fs: fs, bookmarks: bookmarks, store: InMemoryWatchedFolderStore([folder]))
        #expect(!sut.coordinator.canReopen(folder.id))  // nothing has failed yet
        sut.coordinator.start()
        await settle(sut.coordinator, folder.id)
        #expect(sut.coordinator.canReopen(folder.id))

        sut.coordinator.reopen(folder.id)
        await settle(sut.coordinator, folder.id)
        #expect(sut.coordinator.status(of: folder.id) == .broken)  // still not there

        bookmarks.failsResolution = false
        sut.coordinator.reopen(folder.id)
        await settle(sut.coordinator, folder.id)
        #expect(sut.coordinator.status(of: folder.id) == .watching)
        #expect(!sut.coordinator.canReopen(folder.id))
        #expect(fs.exists("/nas/far/\(nfc).txt"))
    }

    /// The system's own windows — a server's sign-in — come up only for a folder the user just asked for, not for
    /// those the app opens by itself.
    @Test func theSystemMayAskOnlyForAFolderTheUserAskedFor() async {
        let folder = WatchedFolder(id: UUID(), bookmarkData: Data("/nas/far".utf8), lastKnownPath: "/nas/far")
        let bookmarks = FakeBookmarks()
        bookmarks.failsResolution = true
        let sut = makeSUT(fs: InMemoryFileSystem(), bookmarks: bookmarks, store: InMemoryWatchedFolderStore([folder]))
        sut.coordinator.start()
        await settle(sut.coordinator, folder.id)
        #expect(bookmarks.mayAsk == [false])

        sut.coordinator.reopen(folder.id)
        await settle(sut.coordinator, folder.id)
        #expect(bookmarks.mayAsk == [false, true])

        sut.coordinator.setEnabled(false, for: folder.id)
        sut.coordinator.setEnabled(true, for: folder.id)
        await settle(sut.coordinator, folder.id)
        #expect(bookmarks.mayAsk == [false, true, true])
    }

    /// Turned off, it isn't tried again — turning it back on does that.
    @Test func aFolderTurnedOffIsNotReopened() async {
        let folder = WatchedFolder(id: UUID(), bookmarkData: Data("/nas/far".utf8), lastKnownPath: "/nas/far")
        let bookmarks = FakeBookmarks()
        bookmarks.failsResolution = true
        let sut = makeSUT(fs: InMemoryFileSystem(), bookmarks: bookmarks, store: InMemoryWatchedFolderStore([folder]))
        sut.coordinator.start()
        await settle(sut.coordinator, folder.id)
        sut.coordinator.setEnabled(false, for: folder.id)
        #expect(!sut.coordinator.canReopen(folder.id))
    }

    /// A folder on a server that isn't connected: the system connects it before it answers, for as long as that takes.
    /// The app doesn't wait — it starts, the other folders are followed, and this one is shown as being opened.
    @Test func aFolderTheSystemIsStillFindingHoldsNothingUp() async {
        let fs = InMemoryFileSystem()
        let near = WatchedFolder(id: UUID(), bookmarkData: Data("/watch/near".utf8), lastKnownPath: "/watch/near")
        let far = WatchedFolder(id: UUID(), bookmarkData: Data("/nas/far".utf8), lastKnownPath: "/nas/far")
        for folder in [near, far] { fs.add(folder.lastKnownPath, isDirectory: true) }
        fs.add("/nas/far/\(nfd).txt")
        let bookmarks = FakeBookmarks()
        let server = bookmarks.holdResolution(of: "/nas/far")
        let sut = makeSUT(fs: fs, bookmarks: bookmarks, store: InMemoryWatchedFolderStore([far, near]))

        sut.coordinator.start()
        await settle(sut.coordinator, near.id)

        #expect(sut.coordinator.status(of: near.id) == .watching)
        #expect(sut.coordinator.status(of: far.id) == .opening)
        #expect(!sut.coordinator.acceptsDrops(into: far.id) && !sut.coordinator.canRescan(far.id))

        server.signal()                                      // connected
        await settle(sut.coordinator, far.id)
        #expect(sut.coordinator.status(of: far.id) == .watching)
        #expect(fs.exists("/nas/far/\(nfc).txt"))
    }

    /// Paused or removed while the system was still finding it, the folder isn't followed once it is found, and the
    /// access taken for it is given back.
    @Test(arguments: [true, false])
    func aFolderLetGoWhileBeingOpenedStaysLetGo(removed: Bool) async {
        let fs = InMemoryFileSystem()
        let far = WatchedFolder(id: UUID(), bookmarkData: Data("/nas/far".utf8), lastKnownPath: "/nas/far")
        fs.add("/nas/far", isDirectory: true)
        let events = FakeFolderEventSource(), bookmarks = FakeBookmarks()
        let server = bookmarks.holdResolution(of: "/nas/far")
        let sut = makeSUT(fs: fs, events: events, bookmarks: bookmarks, store: InMemoryWatchedFolderStore([far]))
        sut.coordinator.start()
        let opening = sut.coordinator.openings[far.id]

        if removed { sut.coordinator.removeFolder(far.id) } else { sut.coordinator.setEnabled(false, for: far.id) }
        server.signal()
        await opening?.value

        #expect(sut.coordinator.folder(far.id) == nil || sut.coordinator.status(of: far.id) == .paused)
        #expect(sut.access.heldPaths.isEmpty)
        #expect(events.activeCount == 0)
    }

    @Test func foldersPersistAcrossInstances() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        let store = InMemoryWatchedFolderStore()

        let first = makeSUT(fs: fs, store: store)
        let id = first.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(first.coordinator, id)
        first.coordinator.setRecursesIntoSubfolders(false, for: id)
        await settle(first.coordinator, id)

        let second = makeSUT(fs: fs, store: store)
        #expect(second.coordinator.folders.count == 1)
        #expect(second.coordinator.folders[0].id == id)
        #expect(second.coordinator.folders[0].lastKnownPath == root)
        #expect(second.coordinator.folders[0].recursesIntoSubfolders == false)
        #expect(second.coordinator.folders[0].isEnabled)
    }

    @Test func removeFolderTearsDownAndPersists() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        let events = FakeFolderEventSource()
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(fs: fs, events: events, store: store)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        sut.coordinator.removeFolder(id)

        #expect(sut.coordinator.folders.isEmpty)
        #expect(events.activeCount == 0)
        #expect(sut.access.heldPaths.isEmpty)
        #expect(sut.coordinator.latestPlans[id] == nil)

        let reloaded = makeSUT(fs: fs, store: store)
        #expect(reloaded.coordinator.folders.isEmpty)
    }

    @Test func addingTheSamePathTwiceKeepsOneEntry() {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        let sut = makeSUT(fs: fs)

        let first = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))
        let second = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))
        #expect(first == second)
        #expect(sut.coordinator.folders.count == 1)
    }

    @Test func aMovedFolderIsFollowedAndItsNewPathKept() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        let moved = "/watch/renamed"
        fs.add(root, isDirectory: true)
        fs.add(moved, isDirectory: true)
        let events = FakeFolderEventSource()
        let bookmarks = FakeBookmarks()
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(fs: fs, events: events, bookmarks: bookmarks, store: store)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)

        // The folder itself moves: the watch re-anchors through the bookmark.
        bookmarks.movedTo = moved
        events.fire(.rootMoved)
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.folder(id)?.lastKnownPath == moved)
        #expect(sut.coordinator.folder(id)?.displayName == "renamed")
        #expect((try? store.load())?.first?.lastKnownPath == moved)
        #expect(sut.access.heldPaths == [moved])            // the old access given back
        #expect(events.activeCount == 1)
    }

    /// The folder's volume is disconnected while the app runs: the folder says it can't be reached and lists nothing,
    /// its access is given back, and it isn't opened again by itself — that would connect the server or the disk
    /// image that was just let go. Once the volume is back the folder is opened again, as it is when the user asks.
    @Test func aFolderWhoseVolumeWasDisconnectedIsOutOfReachUntilTheVolumeIsBack() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/a.txt")
        let events = FakeFolderEventSource()
        let bookmarks = FakeBookmarks()
        let sut = makeSUT(fs: fs, events: events, bookmarks: bookmarks)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.status(of: id) == .watching)
        #expect(sut.coordinator.latestPlans[id]?.items.count == 1)
        let resolutions = bookmarks.mayAsk.count

        events.fire(.rootGone)
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.status(of: id) == .broken)
        #expect(sut.coordinator.latestPlans[id] == nil)
        #expect(!sut.coordinator.acceptsDrops(into: id) && !sut.coordinator.canRescan(id))
        #expect(events.activeCount == 1)                    // the watch stays, to tell when the volume is back
        #expect(sut.access.heldPaths.isEmpty)
        #expect(bookmarks.mayAsk.count == resolutions)      // not opened again by itself
        #expect(!sut.coordinator.hasLiveWatch)

        // A change told meanwhile finds nothing to scan.
        events.fire(.contentsChanged)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.status(of: id) == .broken)

        // The volume is back: the folder is opened without asking, watched and listed.
        events.fire(.rootBack)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.status(of: id) == .watching)
        #expect(bookmarks.mayAsk.last == false)
        #expect(sut.coordinator.latestPlans[id]?.items.count == 1)
        #expect(events.activeCount == 1)
        #expect(sut.access.heldPaths == [root])

        // Gone again, and the user asks before it is told to be back.
        events.fire(.rootGone)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.canReopen(id))
        sut.coordinator.reopen(id)
        await settle(sut.coordinator, id)
        #expect(sut.coordinator.status(of: id) == .watching)
        #expect(bookmarks.mayAsk.last == true)
        #expect(events.activeCount == 1)
        #expect(sut.access.heldPaths == [root])
    }

    /// The volume is told to be back, and the folder can't be opened on it — another disk came in its place.
    @Test func aVolumeThatIsBackWithoutTheFolderLeavesItOutOfReach() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        let events = FakeFolderEventSource()
        let bookmarks = FakeBookmarks()
        let sut = makeSUT(fs: fs, events: events, bookmarks: bookmarks)
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)

        events.fire(.rootGone)
        await settle(sut.coordinator, id)
        bookmarks.failsResolution = true
        events.fire(.rootBack)
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.status(of: id) == .broken)
        #expect(sut.coordinator.canReopen(id))
        #expect(sut.access.heldPaths.isEmpty)
    }

    /// A folder that is turned off has no watch; an event still on its way when it was turned off changes nothing.
    @Test func aDisconnectedVolumeLeavesAFolderThatIsTurnedOffAsItIs() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/a.txt")
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)

        sut.coordinator.setEnabled(false, for: id)
        events.fireLate(.rootGone)
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.status(of: id) == .paused)
        #expect(sut.coordinator.latestPlans[id]?.items.count == 1)     // the last snapshot stays
    }

    @Test func droppedItemsAreCopiedInAndReported() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/a.txt")
        fs.add("/drop/a.txt")
        fs.add("/drop/locked.txt")
        let copier = InMemoryCopier(fileSystem: fs)
        copier.failing = ["/drop/locked.txt"]
        let sut = makeSUT(fs: fs, copier: copier)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        sut.coordinator.copyItems([URL(fileURLWithPath: "/drop/a.txt"), URL(fileURLWithPath: "/drop/locked.txt")],
                                  into: id)
        await settle(sut.coordinator, id)

        #expect(fs.exists("\(root)/a 2.txt"))                // Finder-style, the name was taken
        let kinds = sut.coordinator.activity[id]?.map(\.kind) ?? []
        #expect(kinds.contains(.copied(count: 1, folderName: "box")))
        #expect(kinds.contains(.copyFailed(name: "locked.txt",
                                           reason: FailureReason(.fake(.fileWriteNoPermission)))))
        // Nothing was passed over, and nothing says so.
        #expect(kinds.count == 2)
    }

    /// Sockets, pipes and devices in a folder that was copied in aren't in the copy: how many is told, after the copy.
    @Test func whatACopyPassedOverIsTold() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("/drop/tools", isDirectory: true)
        let copier = InMemoryCopier(fileSystem: fs)
        copier.passedOver = 3
        let sut = makeSUT(fs: fs, copier: copier)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        sut.coordinator.copyItems([URL(fileURLWithPath: "/drop/tools")], into: id)
        await settle(sut.coordinator, id)

        // Newest first: the line about what was left out is the one a collapsed feed shows.
        let kinds = sut.coordinator.activity[id]?.map(\.kind) ?? []
        #expect(kinds.prefix(2) == [.leftOutOfCopy(count: 3), .copied(count: 1, folderName: "box")])
    }

    /// Everything the window and the banner tell of a watched folder names things as Finder shows them; the log's full
    /// paths and the names on disk keep the `:`.
    @Test func namesAreToldAsFinderShowsThem() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box 16:9"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd) 4:3.txt")
        fs.add("\(root)/\(nfd) 1:1.txt")
        fs.failRename(of: "\(root)/\(nfd) 1:1.txt")
        fs.add("/drop/a 2:1.txt")
        fs.add("/drop/b 2:1.txt")
        let copier = InMemoryCopier(fileSystem: fs)
        copier.failing = ["/drop/b 2:1.txt"]
        let sut = makeSUT(fs: fs, copier: copier)
        var lines: [DeveloperLogLine] = []
        sut.coordinator.developerLog = { lines += $0() }

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        sut.coordinator.copyItems(["/drop/a 2:1.txt", "/drop/b 2:1.txt"].map { URL(fileURLWithPath: $0) }, into: id)
        await settle(sut.coordinator, id)

        #expect(sut.coordinator.folder(id)?.displayName == "box 16/9")
        #expect(sut.coordinator.folder(id)?.lastKnownPath == root)
        #expect(sut.spy.folderNames == ["box 16/9"])
        #expect(sut.coordinator.latestPlans[id]?.items.contains { $0.shownName == "\(nfc) 4/3.txt" } == true)

        let refused = FailureReason(.fake(.fileWriteNoPermission))
        let kinds = sut.coordinator.activity[id]?.map(\.kind) ?? []
        #expect(kinds.contains(.composed(oldName: "ㅎㅏㄴㄱㅡㄹ 4/3.txt", newName: "\(nfc) 4/3.txt")))
        #expect(kinds.contains { if case .composeFailed("ㅎㅏㄴㄱㅡㄹ 1/1.txt", _) = $0 { true } else { false } })
        #expect(kinds.contains(.copied(count: 1, folderName: "box 16/9")))
        #expect(kinds.contains(.copyFailed(name: "b 2/1.txt", reason: refused)))

        #expect(fs.exists("\(root)/\(nfc) 4:3.txt"))
        #expect(fs.exists("\(root)/a 2:1.txt"))
        #expect(lines.contains(.composed(from: "\(root)/ㅎㅏㄴㄱㅡㄹ 4:3.txt", to: "\(root)/\(nfc) 4:3.txt")))
    }

    /// A folder that can't be added is named the same way.
    @Test func aFolderThatCantBeAddedIsNamedAsFinderShowsIt() {
        let fs = InMemoryFileSystem()
        fs.add("/watch/16:9", isDirectory: true)
        let bookmarks = FakeBookmarks()
        bookmarks.failsMaking = true
        let sut = makeSUT(fs: fs, bookmarks: bookmarks)

        #expect(sut.coordinator.addFolder(at: URL(fileURLWithPath: "/watch/16:9")) == nil)
        #expect(sut.coordinator.addFailure?.folderName == "16/9")
    }

    @Test func theViewerListsAFolderInPathOrder() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/b.txt")
        fs.add("\(root)/a.txt")
        fs.add("\(root)/c.txt")
        let sut = makeSUT(fs: fs)

        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)

        let names = sut.coordinator.latestPlans[id]?.items.map(\.currentName)
        #expect(names == ["a.txt", "b.txt", "c.txt"])
    }

    /// A file that stays locked is told once, whatever else happens in the folder — and again when the user asks.
    @Test func aLockedFileIsToldOnceUntilTheUserAsks() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        fs.failRename(of: "\(root)/\(nfd).txt")
        let events = FakeFolderEventSource()
        let sut = makeSUT(fs: fs, events: events)
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        #expect(sut.spy.results.map(\.failedCount) == [1])

        for number in 0..<3 {
            fs.add("\(root)/\(number).txt")
            events.fire(.contentsChanged)
            await settle(sut.coordinator, id)
        }
        #expect(sut.spy.results.count == 1)
        #expect(sut.coordinator.activity[id]?.count == 1)
        #expect(sut.coordinator.latestPlans[id]?.items.count { $0.failure != nil } == 1)

        sut.coordinator.rescan(id)
        await settle(sut.coordinator, id)
        #expect(sut.spy.results.map(\.failedCount) == [1, 1])
    }

    /// Holds the first reading of a folder's entries until the returned semaphore is signalled, and returns once
    /// that reading has begun.
    private func holdingTheFirstListing(of fs: InMemoryFileSystem, _ start: () -> Void) async -> DispatchSemaphore {
        let begun = DispatchSemaphore(value: 0), goesOn = DispatchSemaphore(value: 0)
        fs.whileListing = {
            begun.signal()
            goesOn.wait()
            goesOn.signal()             // the readings after it go straight on
        }
        start()
        #expect(await begun.signalled())
        return goesOn
    }

    /// A folder removed while a pass is at work in it: what the pass found is of a folder no longer in the list, and
    /// nothing is told or kept of it.
    @Test func aPassThatEndsAfterItsFolderWasRemovedTellsNothing() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("\(root)/\(nfd).txt")
        let sut = makeSUT(fs: fs)
        var id: UUID?
        let goesOn = await holdingTheFirstListing(of: fs) {
            id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))
        }

        sut.coordinator.removeFolder(id!)
        goesOn.signal()
        await settle(sut.coordinator, id!)

        #expect(fs.exists("\(root)/\(nfc).txt"))           // the pass itself went on to its end
        #expect(sut.spy.results.isEmpty)
        #expect(sut.coordinator.latestPlans[id!] == nil)
        #expect(sut.coordinator.activity[id!] == nil)
        #expect(sut.access.heldPaths.isEmpty)
    }

    /// A folder moved while a pass is at work in it: what failed at the old place isn't told, and the pass at the
    /// new place tells what is there.
    @Test func aPassThatEndsAfterItsFolderMovedLeavesTheTellingToTheNextOne() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        let moved = "/watch/renamed"
        for place in [root, moved] {
            fs.add(place, isDirectory: true)
            fs.add("\(place)/\(nfd).txt")
            fs.failRename(of: "\(place)/\(nfd).txt")
        }
        let events = FakeFolderEventSource()
        let bookmarks = FakeBookmarks()
        let sut = makeSUT(fs: fs, events: events, bookmarks: bookmarks)
        // The first pass is told, so the one held is the pass an event asks for.
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        #expect(sut.spy.folderNames == ["box"])

        let goesOn = await holdingTheFirstListing(of: fs) { sut.coordinator.rescan(id) }
        bookmarks.movedTo = moved
        events.fire(.rootMoved)
        for _ in 0..<20 { await Task.yield() }
        while let task = sut.coordinator.openings[id] { await task.value }
        goesOn.signal()
        await settle(sut.coordinator, id)

        #expect(sut.spy.folderNames == ["box", "renamed"])
        #expect(sut.spy.results.map(\.failedCount) == [1, 1])
        #expect(sut.coordinator.latestPlans[id]?.items.map { $0.url.deletingLastPathComponent().path } == [moved])
    }

    /// A folder let go in the middle of a copy keeps its access until the copy is done.
    @Test func accessIsGivenBackOnlyWhenNothingIsAtWorkInTheFolder() async {
        let fs = InMemoryFileSystem()
        let root = "/watch/box"
        fs.add(root, isDirectory: true)
        fs.add("/drop/a.txt")
        let copier = InMemoryCopier(fileSystem: fs)
        let sut = makeSUT(fs: fs, copier: copier)
        let id = sut.coordinator.addFolder(at: URL(fileURLWithPath: root))!
        await settle(sut.coordinator, id)
        let access = sut.access
        let begun = DispatchSemaphore(value: 0), goesOn = DispatchSemaphore(value: 0)
        copier.whileCopying = {
            begun.signal()
            goesOn.wait()
        }

        sut.coordinator.copyItems([URL(fileURLWithPath: "/drop/a.txt")], into: id)
        #expect(await begun.signalled())
        sut.coordinator.removeFolder(id)
        #expect(access.heldPaths == [root])

        goesOn.signal()
        for _ in 0..<1_000 where !access.heldPaths.isEmpty {
            try? await Task.sleep(for: .milliseconds(1))
        }
        #expect(access.heldPaths.isEmpty)
        #expect(fs.exists("\(root)/a.txt"))
    }
}
