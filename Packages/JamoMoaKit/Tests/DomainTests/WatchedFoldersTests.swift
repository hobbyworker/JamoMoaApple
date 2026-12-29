import Domain
import Fakes
import Foundation
import Testing

/// The watched-folder list's rules: one entry per path, saved on every change,
/// and a stale bookmark or a moved folder refreshed while its access is held.
struct WatchedFoldersTests {
    private func makeSUT(
        store: InMemoryWatchedFolderStore = InMemoryWatchedFolderStore(),
        bookmarks: FakeBookmarks = FakeBookmarks(),
        access: FakeScopedAccess = FakeScopedAccess()
    ) -> WatchedFolders {
        WatchedFolders(store: store, bookmarks: bookmarks, access: access, events: FakeFolderEventSource(),
                       newID: SequentialIDs().source)
    }

    @Test func addingSavesTheNewFolder() throws {
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(store: store)

        let addition = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])

        #expect(addition.added)
        #expect(addition.folders.count == 1)
        #expect(addition.folders[0].id == addition.id)
        #expect(addition.folders[0].isEnabled)
        #expect(addition.folders[0].recursesIntoSubfolders)
        #expect(try store.load() == addition.folders)
    }

    /// A kept list this build can't read — another build's — is never written over: a folder added on top of what
    /// was read (nothing) isn't saved over it.
    @Test func aKeptListThatCantBeReadIsNotWrittenOverByAnAddition() throws {
        let store = InMemoryWatchedFolderStore()
        store.holdUnreadableList()
        let sut = makeSUT(store: store)

        _ = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])

        #expect(store.saveCount == 0)
        #expect(store.holdsUnreadableList)
    }

    /// A watch the system doesn't start is none — not one that never fires.
    @Test func aWatchThatCantBeStartedIsNone() {
        let events = FakeFolderEventSource()
        let sut = WatchedFolders(store: InMemoryWatchedFolderStore(), bookmarks: FakeBookmarks(),
                                 access: FakeScopedAccess(), events: events, newID: SequentialIDs().source)
        let folder = URL(fileURLWithPath: "/watch/box")
        events.failsToStart = true
        #expect(sut.watch(folder) { _ in } == nil)
        events.failsToStart = false
        let watch = sut.watch(folder) { _ in }
        #expect(watch != nil && events.activeCount == 1)
        watch?.cancel()
        #expect(events.activeCount == 0)
    }

    /// The folders the store couldn't read beside the rest are counted through, for whoever tells the user.
    @Test func foldersThatCouldntBeReadAreCounted() {
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(store: store, bookmarks: FakeBookmarks())
        #expect(sut.unreadableCount() == 0)
        store.holdUnreadableFolders(2)
        #expect(sut.unreadableCount() == 2)
    }

    /// Every change leaves a kept list that can't be read as it is — and still returns the changed list, which lasts
    /// while the app runs.
    @Test func noChangeWritesOverAKeptListThatCantBeRead() throws {
        let store = InMemoryWatchedFolderStore()
        let bookmarks = FakeBookmarks()
        let sut = makeSUT(store: store, bookmarks: bookmarks)
        #expect(throws: StoreFailure.unreadable) { try InMemoryWatchedFolderStore.unreadable().load() }
        store.holdUnreadableList()
        #expect(throws: StoreFailure.unreadable) { try sut.load() }

        let added = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])
        #expect(added.added && added.folders.count == 1)
        let disabled = try #require(sut.setEnabled(false, for: added.id, in: added.folders))
        #expect(!disabled[0].isEnabled)
        #expect(sut.setRecursesIntoSubfolders(false, for: added.id, in: added.folders)?[0].recursesIntoSubfolders == false)
        bookmarks.movedTo = "/watch/renamed"
        #expect(sut.takeUp(try sut.open(added.folders[0], mayAsk: false), in: added.folders)[0].lastKnownPath == "/watch/renamed")
        #expect(sut.remove(added.id, from: added.folders).isEmpty)

        #expect(store.saveCount == 0)
        #expect(store.holdsUnreadableList)
    }

    @Test func theSamePathInEitherFormIsOneEntry() throws {
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(store: store)
        let nfc = "/watch/한글"
        let first = try sut.add(URL(fileURLWithPath: nfc), to: [])

        let second = try sut.add(URL(fileURLWithPath: nfc.decomposedStringWithCanonicalMapping),
                                 to: first.folders)

        #expect(!second.added)
        #expect(second.id == first.id)
        #expect(second.folders == first.folders)
        #expect(store.saveCount == 1)                       // nothing new to save
    }

    @Test func unchangedSwitchesSaveNothing() throws {
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(store: store)
        let added = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])

        #expect(sut.setEnabled(true, for: added.id, in: added.folders) == nil)
        #expect(sut.setEnabled(true, for: UUID(), in: added.folders) == nil)
        #expect(store.saveCount == 1)

        let disabled = sut.setEnabled(false, for: added.id, in: added.folders)
        #expect(disabled?[0].isEnabled == false)
        #expect(try store.load()[0].isEnabled == false)
        let shallow = sut.setRecursesIntoSubfolders(false, for: added.id, in: added.folders)
        #expect(shallow?[0].recursesIntoSubfolders == false)
        #expect(store.saveCount == 3)
    }

    @Test func removingSaves() throws {
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(store: store)
        let added = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])

        #expect(sut.remove(added.id, from: added.folders).isEmpty)
        #expect(try store.load().isEmpty)
    }

    @Test func openingHoldsAccessAndRefreshesWhatTheSystemReports() throws {
        let store = InMemoryWatchedFolderStore()
        let bookmarks = FakeBookmarks()
        let access = FakeScopedAccess()
        let sut = makeSUT(store: store, bookmarks: bookmarks, access: access)
        let added = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])
        let folder = added.folders[0]

        // The folder moved, and the system calls its bookmark stale.
        bookmarks.movedTo = "/watch/renamed"
        bookmarks.reportsStale = true
        let opened = try sut.open(folder, mayAsk: false)
        let folders = sut.takeUp(opened, in: added.folders)

        #expect(opened.url.path == "/watch/renamed")
        #expect(access.heldPaths == ["/watch/renamed"])
        #expect(folders[0].lastKnownPath == "/watch/renamed")
        #expect(folders[0].bookmarkData == Data("/watch/renamed".utf8))  // minted again
        #expect(try store.load() == folders)

        opened.access.end()
        #expect(access.heldPaths.isEmpty)
    }

    @Test func openingAnUnmovedFolderSavesNothing() throws {
        let store = InMemoryWatchedFolderStore()
        let sut = makeSUT(store: store)
        let added = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])

        let opened = try sut.open(added.folders[0], mayAsk: false)

        #expect(sut.takeUp(opened, in: added.folders) == added.folders)
        #expect(store.saveCount == 1)
    }

    /// Opening can take long; what the user chose meanwhile stands, and a folder removed meanwhile doesn't come back.
    @Test func whatChangedWhileAFolderWasOpenedStands() throws {
        let bookmarks = FakeBookmarks()
        let sut = makeSUT(bookmarks: bookmarks)
        let added = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])
        bookmarks.movedTo = "/watch/renamed"
        let opened = try sut.open(added.folders[0], mayAsk: false)

        let shallow = try #require(sut.setRecursesIntoSubfolders(false, for: added.id, in: added.folders))
        let folders = sut.takeUp(opened, in: shallow)

        #expect(folders[0].lastKnownPath == "/watch/renamed")
        #expect(!folders[0].recursesIntoSubfolders)
        #expect(sut.takeUp(opened, in: []).isEmpty)
    }

    @Test func aFolderWhoseBookmarkNoLongerResolvesThrows() throws {
        let bookmarks = FakeBookmarks()
        let access = FakeScopedAccess()
        let sut = makeSUT(bookmarks: bookmarks, access: access)
        let added = try sut.add(URL(fileURLWithPath: "/watch/box"), to: [])

        bookmarks.failsResolution = true
        #expect(throws: FileFailure.fake(.fileNoSuchFile)) { try sut.open(added.folders[0], mayAsk: false) }
        #expect(access.heldPaths.isEmpty)                    // nothing taken
    }
}
