import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// The row-buttons list behind the Quick Actions column. The load rules and
/// the never-empty invariant are the parts a UI bug would silently break.
@MainActor
struct RowActionSelectionTests {
    private func defaults() -> InMemoryPreferenceStore {
        InMemoryPreferenceStore()
    }

    private func makeSUT(_ preferences: InMemoryPreferenceStore,
                         catalog: [RowAction] = RowAction.manualCatalog) -> RowActionSelection {
        RowActionSelection(list: .manualRowActions,
                           catalog: catalog,
                           lists: ItemLists(store: preferences))
    }

    @Test func firstRunShowsTheWholeCatalog() {
        let sut = makeSUT(defaults())
        #expect(sut.items == RowAction.manualCatalog)
        #expect(sut.hidden.isEmpty)
    }

    @Test func hidingAndOrderPersistAcrossInstances() {
        let store = defaults()
        let first = makeSUT(store)
        first.hide(.convert)
        first.move(.remove, onto: .copyName)

        let second = makeSUT(store)
        #expect(second.items == first.items)
        #expect(!second.contains(.convert))
        #expect(second.hidden == [.convert])
    }

    /// A move without a pointer goes onto the chip one place earlier or later — none at the row's ends, and none for
    /// a hidden action.
    @Test func aMoveWithoutAPointerGoesOntoTheNeighbor() {
        let sut = makeSUT(defaults())
        sut.hide(.remove)
        #expect(sut.items == [.convert, .copyName, .revealInFinder])

        #expect(sut.neighbor(of: .copyName, by: -1) == .convert)
        #expect(sut.neighbor(of: .copyName, by: 1) == .revealInFinder)
        #expect(sut.neighbor(of: .convert, by: -1) == nil)
        #expect(sut.neighbor(of: .revealInFinder, by: 1) == nil)
        #expect(sut.neighbor(of: .remove, by: -1) == nil)

        sut.place(.copyName, onto: sut.neighbor(of: .copyName, by: 1)!)
        #expect(sut.items == [.convert, .revealInFinder, .copyName])
    }

    @Test func theLastVisibleButtonCannotBeHidden() {
        let sut = makeSUT(defaults())
        for action in RowAction.manualCatalog.dropLast() {
            sut.hide(action)
        }
        let survivor = sut.items[0]
        #expect(!sut.canHide(survivor))

        sut.hide(survivor)
        #expect(sut.items == [survivor])   // refused

        sut.toggle(survivor)               // the click path is refused too
        #expect(sut.items == [survivor])
    }

    @Test func storedIdsOutsideTheCatalogAreDropped() {
        let store = defaults()
        // convert/remove belong to the manual window only — a watched-window
        // list must never surface them.
        store.set(["convert", "copyName", "bogus"], for: .manualRowActions)
        let sut = makeSUT(store, catalog: RowAction.watchedCatalog)
        #expect(sut.items == [.copyName])
    }

    @Test func aStoredListThatFiltersToNothingFallsBackToTheCatalog() {
        let store = defaults()
        store.set(["convert", "remove"], for: .manualRowActions)
        let sut = makeSUT(store, catalog: RowAction.watchedCatalog)
        // Unlike the quick-options bar, an empty row is not a legal state.
        #expect(sut.items == RowAction.watchedCatalog)
    }

    @Test func showInsertsAtThePositionAndIgnoresOffCatalogActions() {
        let sut = makeSUT(defaults(), catalog: RowAction.watchedCatalog)
        sut.hide(.copyName)
        sut.show(.copyName, at: 0)
        #expect(sut.items == [.copyName, .revealInFinder])

        sut.show(.remove)                  // not in the watched catalog
        #expect(sut.items == [.copyName, .revealInFinder])
    }

    /// A chip dragged onto a shown one: a shown chip takes that place, a hidden one is shown there. Onto itself or onto
    /// a hidden chip, nothing moves — and hiding what isn't shown writes nothing.
    @Test func aDraggedChipIsPlacedWhereItIsDropped() {
        let store = defaults()
        let sut = makeSUT(store)
        sut.place(.remove, onto: .convert)                        // a shown chip, last → first
        #expect(sut.items == [.remove, .convert, .copyName, .revealInFinder])

        sut.hide(.copyName)
        sut.place(.copyName, onto: .convert)                      // a hidden chip crosses in at that place
        #expect(sut.items == [.remove, .copyName, .convert, .revealInFinder])

        sut.hide(.revealInFinder)
        let kept = store.kept(.manualRowActions)
        sut.place(.convert, onto: .convert)                       // onto itself
        sut.place(.convert, onto: .revealInFinder)                // onto a chip not in the row
        sut.hide(.revealInFinder)                                 // already hidden
        #expect(sut.items == [.remove, .copyName, .convert])
        #expect(store.kept(.manualRowActions) == kept)
    }

    /// A kept list this build can't read shows the whole catalog, and changes last while the app runs without being
    /// written over what is kept.
    @Test func aKeptListThatCantBeReadShowsTheCatalogAndIsNeverWrittenOver() {
        let store = defaults()
        store.holdUnreadable(.manualRowActions)
        let sut = makeSUT(store)
        #expect(sut.items == RowAction.manualCatalog)

        sut.hide(.convert)
        sut.place(.remove, onto: .copyName)

        #expect(sut.items == [.remove, .copyName, .revealInFinder])
        #expect(store.holdsUnreadable(.manualRowActions))
    }

    /// The settings were replaced beneath the running app: the row shows what is kept now, reading it writes nothing,
    /// and the next change is made to that.
    @Test func aRereadRowGoesOnFromWhatIsKeptNow() {
        let store = defaults()
        let sut = makeSUT(store)
        sut.hide(.convert)

        store.set(["remove", "convert", "copyName"], for: .manualRowActions)
        sut.reread()
        #expect(sut.items == [.remove, .convert, .copyName])
        #expect(store.kept(.manualRowActions) == ["remove", "convert", "copyName"])

        sut.hide(.convert)
        #expect(store.kept(.manualRowActions) == ["remove", "copyName"])
    }

    @Test func moveTakesTheTargetsPlaceInBothDirections() {
        let sut = makeSUT(defaults())
        sut.move(.remove, onto: .convert)  // last → first
        #expect(sut.items == [.remove, .convert, .copyName, .revealInFinder])

        sut.move(.remove, onto: .revealInFinder)  // first → last
        #expect(sut.items == [.convert, .copyName, .revealInFinder, .remove])
    }
}
