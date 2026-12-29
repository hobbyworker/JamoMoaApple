import Domain
import Fakes
import Testing

/// The windows' kept lists of ids: a list is kept whole, and a kept list this build can't read is never written over.
struct ItemListsTests {
    /// What another build kept — or a damaged value — stays as it is; other lists are kept as usual.
    @Test func aKeptListThatCantBeReadIsNeverWrittenOver() {
        let store = InMemoryPreferenceStore()
        store.holdUnreadable(.manualRowActions)
        let lists = ItemLists(store: store)

        lists.keep(["copyName"], as: .manualRowActions)
        lists.keep(["copyName"], as: .watchedRowActions)

        #expect(store.holdsUnreadable(.manualRowActions))
        #expect(store.kept(.watchedRowActions) == ["copyName"])
    }
}
