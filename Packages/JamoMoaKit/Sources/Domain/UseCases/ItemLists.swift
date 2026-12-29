import Foundation

/// The ordered lists of ids the windows keep between launches — which quick options a bar shows, which buttons the rows
/// show. The ids belong to the catalogs that offer them. A list is kept whole, and never over a kept list that can't be
/// read.
public nonisolated struct ItemLists: Sendable {
    private let store: PreferenceStore

    public init(store: PreferenceStore) {
        self.store = store
    }

    /// `nil` when the list was never kept. Throws when what is kept can't be read — and then nothing is written over
    /// it.
    public func ids(_ list: ItemList) throws(StoreFailure) -> [String]? {
        try store.ids(list)
    }

    /// Keeps `ids` as the list — over a kept list that can be read. One that can't is left as it is: another build may
    /// have written it, and this list would take its place. The change then lasts while the app runs.
    public func keep(_ ids: [String], as list: ItemList) {
        do {
            _ = try store.ids(list)
        } catch {
            return
        }
        store.set(ids, for: list)
    }
}
