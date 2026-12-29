import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// Every list the app keeps whole is taken over again together — a model left out would write its old list over the
/// settings that replaced it.
@MainActor
struct KeptListsTests {
    private struct SUT {
        let lists: KeptLists
        let preferences: InMemoryPreferenceStore
        let folders: InMemoryWatchedFolderStore
    }

    private func makeSUT() -> SUT {
        let preferences = InMemoryPreferenceStore()
        let folders = InMemoryWatchedFolderStore()
        let fs = InMemoryFileSystem()
        let ids = SequentialIDs()
        let coordinator = WatchedFolderCoordinator(
            library: WatchedFolders(store: folders, bookmarks: FakeBookmarks(), access: FakeScopedAccess(),
                                    events: FakeFolderEventSource(), newID: ids.source),
            scan: ScanWatchedFolderUseCase(fileSystem: fs, newID: ids.source),
            copy: CopyIntoFolderUseCase(fileSystem: fs, copier: InMemoryCopier(fileSystem: fs)),
            now: { Date(timeIntervalSince1970: 1_000) },
            newID: ids.source,
            notify: { _, _ in })
        return SUT(lists: KeptLists(lists: ItemLists(store: preferences), watchedFolders: coordinator),
                   preferences: preferences, folders: folders)
    }

    @Test func eachModelStartsFromItsOwnList() {
        let sut = makeSUT()
        #expect(sut.lists.quickOptions.items == QuickOptionItem.manualCatalog)
        #expect(sut.lists.watchedQuickOptions.items == QuickOptionItem.watchedCatalog)
        #expect(sut.lists.rowActions.items == RowAction.manualCatalog)
        #expect(sut.lists.watchedRowActions.items == RowAction.watchedCatalog)
        #expect(sut.lists.watchedFolders.folders.isEmpty)
    }

    /// The settings are replaced beneath the models: all five show what is kept now, none its old list.
    @Test func everyListIsTakenOverAgain() {
        let sut = makeSUT()
        let folder = WatchedFolder(id: UUID(), bookmarkData: Data("b".utf8), isEnabled: false,
                                   lastKnownPath: "/watched/한글")
        sut.preferences.set([QuickOptionItem.composeName.keptName], for: .manualQuickOptions)
        sut.preferences.set([QuickOptionItem.watchedRowActions.keptName], for: .watchedQuickOptions)
        sut.preferences.set([RowAction.remove.keptName, RowAction.convert.keptName], for: .manualRowActions)
        sut.preferences.set([RowAction.revealInFinder.keptName], for: .watchedRowActions)
        sut.folders.save([folder])

        sut.lists.reread()

        #expect(sut.lists.quickOptions.items == [.composeName])
        #expect(sut.lists.watchedQuickOptions.items == [.watchedRowActions])
        #expect(sut.lists.rowActions.items == [.remove, .convert])
        #expect(sut.lists.watchedRowActions.items == [.revealInFinder])
        #expect(sut.lists.watchedFolders.folders.map(\.id) == [folder.id])
    }

    /// What was taken over is what the next change keeps — nothing of the old lists goes back into the store.
    @Test func aChangeAfterwardsKeepsTheNewLists() {
        let sut = makeSUT()
        sut.preferences.set([RowAction.remove.keptName, RowAction.convert.keptName], for: .manualRowActions)
        sut.preferences.set([QuickOptionItem.composeName.keptName, QuickOptionItem.rowActions.keptName],
                            for: .manualQuickOptions)
        sut.lists.reread()

        sut.lists.rowActions.hide(.convert)
        sut.lists.quickOptions.remove(.rowActions)

        #expect((try? sut.preferences.ids(.manualRowActions)) == [RowAction.remove.keptName])
        #expect((try? sut.preferences.ids(.manualQuickOptions)) == [QuickOptionItem.composeName.keptName])
    }
}
