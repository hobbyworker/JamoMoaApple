import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

@MainActor
struct QuickOptionsSelectionTests {
    private func freshDefaults() -> InMemoryPreferenceStore {
        InMemoryPreferenceStore()
    }

    @Test func firstRunShowsTheWholeCatalog() {
        let defaults = freshDefaults()
        #expect(QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults)).items
                == QuickOptionItem.manualCatalog)
        #expect(QuickOptionsSelection.watchedBar(lists: ItemLists(store: defaults)).items
                == QuickOptionItem.watchedCatalog)
    }

    /// A move without a pointer goes onto the bar's item one place earlier or later — none at the bar's ends, and
    /// none for an item that isn't on the bar.
    @Test func aMoveWithoutAPointerGoesOntoTheNeighbor() throws {
        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: freshDefaults()))
        let items = selection.items
        try #require(items.count >= 3)
        selection.remove(items[2])

        #expect(selection.neighbor(of: items[0], by: -1) == nil)
        #expect(selection.neighbor(of: items[0], by: 1) == items[1])
        #expect(selection.neighbor(of: items[1], by: -1) == items[0])
        #expect(selection.neighbor(of: items[2], by: 1) == nil)             // not on the bar
        #expect(selection.neighbor(of: try #require(selection.items.last), by: 1) == nil)

        selection.place(items[0], onto: try #require(selection.neighbor(of: items[0], by: 1)))
        #expect(Array(selection.items.prefix(2)) == [items[1], items[0]])
    }

    /// The catalog-shrink migration path: ids of removed cases
    /// ("launchAtLogin", "alwaysShowsSection", …) and ids belonging to the
    /// *other* window's bar are dropped on load; the surviving order is kept.
    @Test func unknownAndOffCatalogStoredIdsAreDropped() {
        let defaults = freshDefaults()
        defaults.set(
            ["launchAtLogin", "composeName", "watchedAlwaysOnTop",
             "alwaysShowsSection", "alwaysOnTop", "bogus"],
            for: .manualQuickOptions)
        // Isolate the filter from the new-options merge (its own test).
        defaults.set(QuickOptionItem.manualCatalog.map(\.keptName),
                     for: .manualQuickOptionsOffered)

        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        #expect(selection.items == [.composeName, .alwaysOnTop])
    }

    /// A bar's kept list, or its record of what it has offered, that this build can't read: the bar shows the whole
    /// catalog, and neither is written over — a change lasts while the app runs.
    @Test func keptListsThatCantBeReadAreNeverWrittenOver() {
        let defaults = freshDefaults()
        defaults.holdUnreadable(.manualQuickOptions)
        defaults.holdUnreadable(.manualQuickOptionsOffered)

        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        #expect(selection.items == QuickOptionItem.manualCatalog)
        selection.remove(.alwaysOnTop)

        #expect(selection.items == QuickOptionItem.manualCatalog.filter { $0 != .alwaysOnTop })
        #expect(defaults.holdsUnreadable(.manualQuickOptions))
        #expect(defaults.holdsUnreadable(.manualQuickOptionsOffered))
    }

    /// A record of offered items that can't be read doesn't say which options are new: the kept bar stays as it is, and
    /// an option the user took off doesn't come back to be kept.
    @Test func anUnreadableRecordOfOfferedItemsLeavesTheKeptBarAlone() throws {
        let defaults = freshDefaults()
        defaults.set([QuickOptionItem.composeName.keptName], for: .manualQuickOptions)
        defaults.holdUnreadable(.manualQuickOptionsOffered)

        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))

        #expect(selection.items == [.composeName])
        #expect(try defaults.ids(.manualQuickOptions) == [QuickOptionItem.composeName.keptName])
        #expect(defaults.holdsUnreadable(.manualQuickOptionsOffered))
    }

    /// An emptied bar is a deliberate choice — the catalog default applies
    /// only when the list has never been kept.
    @Test func deliberatelyEmptySelectionStaysEmpty() {
        let defaults = freshDefaults()
        defaults.set([String](), for: .manualQuickOptions)
        // Everything already offered — otherwise the new-options-default-on
        // merge would (correctly) put the unseen ones back.
        defaults.set(QuickOptionItem.manualCatalog.map(\.keptName),
                     for: .manualQuickOptionsOffered)
        #expect(QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults)).items.isEmpty)
    }

    /// A catalog option the user has never seen defaults to **on**, joining
    /// a bar they'd already curated.
    @Test func newlyOfferedOptionsJoinAnExistingBar() {
        let defaults = freshDefaults()
        defaults.set([QuickOptionItem.composeName.keptName], for: .manualQuickOptions)
        defaults.set([QuickOptionItem.composeName.keptName],
                     for: .manualQuickOptionsOffered)

        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        let expected = [.composeName]
            + QuickOptionItem.manualCatalog.filter { $0 != .composeName }
        #expect(selection.items == expected)
    }

    /// …but only once: removing it afterwards sticks.
    @Test func aRemovedOptionIsNotResurrected() {
        let defaults = freshDefaults()
        let first = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        first.remove(.rowActions)

        let reloaded = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        #expect(!reloaded.contains(.rowActions))
    }

    /// An install predating the offered bookkeeping keeps its curated list
    /// and gains exactly the options added since.
    @Test func preTrackingInstallGainsOnlyTheOptionsAddedSince() {
        let defaults = freshDefaults()
        defaults.set([QuickOptionItem.alwaysOnTop.keptName], for: .manualQuickOptions)
        // No offered list at all — that's what "pre-tracking" means.

        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        let addedSince = QuickOptionItem.manualCatalog.filter {
            !QuickOptionItem.offeredBeforeTracking.contains($0) && $0 != .alwaysOnTop
        }
        #expect(selection.items == [.alwaysOnTop] + addedSince)
        #expect(!addedSince.isEmpty)   // the case this migration exists for
    }

    @Test func addAndRemovePersistAcrossInstances() {
        let defaults = freshDefaults()
        let first = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        first.remove(.addFolderContents)
        first.remove(.alwaysOnTop)
        first.add(.alwaysOnTop)               // re-added → rejoins at the end

        // Derived from the catalog rather than spelled out, so growing the
        // catalog doesn't false-fail this: what's asserted is the *rule* —
        // survivors keep catalog order, the re-added item lands last.
        let survivors = QuickOptionItem.manualCatalog
            .filter { $0 != .addFolderContents && $0 != .alwaysOnTop }
        let reloaded = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        #expect(reloaded.items == survivors + [.alwaysOnTop])
    }

    @Test func addingAnAlreadyPresentItemIsANoOp() {
        let defaults = freshDefaults()
        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        selection.add(.composeName)
        #expect(selection.items == QuickOptionItem.manualCatalog)
    }

    /// What the bar doesn't show comes in catalog order — the screen draws what it is given. Another window's items
    /// aren't let in.
    @Test func hiddenItemsFollowTheCatalog() {
        let defaults = freshDefaults()
        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        #expect(selection.catalog == QuickOptionItem.manualCatalog)
        #expect(selection.hidden.isEmpty)

        selection.remove(.composeName)
        selection.remove(.addFolderContents)
        #expect(selection.hidden == [.addFolderContents, .composeName])   // catalog order, not removal order

        selection.add(.watchedAlwaysOnTop)                                 // the other window's — refused
        #expect(!selection.contains(.watchedAlwaysOnTop))
        #expect(QuickOptionsSelection.watchedBar(lists: ItemLists(store: defaults)).catalog
                == QuickOptionItem.watchedCatalog)
    }

    /// Where a dropped item goes — a bar item moves into the slot it is dropped on (forward or back), a hidden one goes
    /// in at that slot.
    @Test func aDroppedItemTakesThePlaceItIsDroppedOn() {
        let defaults = freshDefaults()
        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        let bar = QuickOptionItem.manualCatalog                           // all five, in catalog order
        #expect(selection.items == bar)

        selection.place(bar[0], onto: bar[2])                             // forward: lands in the target's slot
        #expect(selection.items == [bar[1], bar[2], bar[0], bar[3], bar[4]])
        selection.place(bar[0], onto: bar[4])                             // onto the last → at the very end
        #expect(selection.items == [bar[1], bar[2], bar[3], bar[4], bar[0]])
        selection.place(bar[0], onto: bar[1])                             // back to the front
        #expect(selection.items == bar)

        selection.remove(bar[3])
        selection.place(bar[3], onto: bar[1])                             // a hidden one crosses in at that place
        #expect(selection.items == [bar[0], bar[3], bar[1], bar[2], bar[4]])

        selection.place(bar[1], onto: bar[1])                             // onto itself — nothing moves
        selection.place(.watchedRowActions, onto: bar[1])                 // another window's — refused
        #expect(selection.items == [bar[0], bar[3], bar[1], bar[2], bar[4]])
        #expect(QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults)).items
                == [bar[0], bar[3], bar[1], bar[2], bar[4]])              // kept
    }

    /// The settings were replaced beneath the running app: the bar shows what is kept now, and the next change is made
    /// to that — not to the bar as it was.
    @Test func aRereadBarGoesOnFromWhatIsKeptNow() {
        let defaults = freshDefaults()
        let selection = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        selection.remove(.composeName)

        let imported: [QuickOptionItem] = [.rowActions, .composeName, .alwaysOnTop]
        defaults.set(imported.map(\.keptName), for: .manualQuickOptions)
        selection.reread()
        #expect(selection.items == imported)
        #expect(defaults.kept(.manualQuickOptions) == imported.map(\.keptName))

        selection.remove(.rowActions)
        #expect(defaults.kept(.manualQuickOptions) == ["composeName", "alwaysOnTop"])
    }

    /// The two windows' selections are independent stores.
    @Test func manualAndWatchedSelectionsDoNotInterfere() {
        let defaults = freshDefaults()
        let manual = QuickOptionsSelection.manualBar(lists: ItemLists(store: defaults))
        let watched = QuickOptionsSelection.watchedBar(lists: ItemLists(store: defaults))

        watched.remove(.watchedAlwaysOnTop)
        #expect(manual.items == QuickOptionItem.manualCatalog)
        // The watched store lost exactly that item and the manual one is
        // untouched. (An emptied bar staying empty is its own test.)
        let reloadedWatched = QuickOptionsSelection.watchedBar(lists: ItemLists(store: defaults))
        #expect(reloadedWatched.items
                == QuickOptionItem.watchedCatalog.filter { $0 != .watchedAlwaysOnTop })
    }
}
