import Domain
import Foundation
import Observation

/// One Features-pane option that can be surfaced in a window's quick-options
/// bar. The catalog is deliberately scoped to the **Features** pane only:
/// quick options are per-window workflow toggles, not a mirror of all of
/// Settings — app-level controls (launch at login, appearance,
/// notifications…) live in their panes and nowhere else.
///
/// Each window has its own catalog:
///   - ``manualCatalog`` → the Manual Convert (main) window's bar;
///   - ``watchedCatalog`` → the Watched Folders window's bar.
///
/// ``keptName`` is the stable id ``QuickOptionsSelection`` keeps.
/// (Ids of *removed* cases in a user's stored selection are dropped silently
/// on load, so shrinking the catalog needs no migration of its own.)
public enum QuickOptionItem: KeptChoice, Identifiable, Sendable {
    // Features ▸ Manual Convert
    case addFolderContents
    case alwaysOnTop
    case composeName
    case includeExtension
    /// The row-buttons editor (``RowActionsEditor``) — not a toggle but a
    /// small control, hence the "each catalog item renders as its real
    /// control" rule doing real work here.
    case rowActions
    // Features ▸ Watched Folders
    /// The Watched Folders window's own "always on top" — independent of the
    /// main window's flag, like the log window's.
    case watchedAlwaysOnTop
    /// The watched window's own row-buttons editor. A separate case from
    /// ``rowActions`` for the same reason the two always-on-top flags are
    /// separate: catalogs are per-window, and stored ids are filtered by
    /// catalog so one window's id can never leak into the other's bar.
    case watchedRowActions

    public var id: Self { self }

    public var keptName: String {
        switch self {
        case .addFolderContents: "addFolderContents"
        case .alwaysOnTop: "alwaysOnTop"
        case .composeName: "composeName"
        case .includeExtension: "includeExtension"
        case .rowActions: "rowActions"
        case .watchedAlwaysOnTop: "watchedAlwaysOnTop"
        case .watchedRowActions: "watchedRowActions"
        }
    }

    /// What the Manual Convert window's bar can show, in bar order.
    public static let manualCatalog: [QuickOptionItem] = [
        .addFolderContents, .alwaysOnTop, .composeName, .includeExtension,
        .rowActions,
    ]

    /// What the Watched Folders window's bar can show, in bar order.
    public static let watchedCatalog: [QuickOptionItem] = [
        .watchedAlwaysOnTop, .watchedRowActions,
    ]

    /// The catalog as it stood before ``QuickOptionsSelection`` started
    /// recording which options a user has been *offered*. Read exactly once
    /// per existing install, to seed that record — so the options added in
    /// that release count as new (and default **on**) while everything older
    /// keeps whatever the user had curated. Never add to this list; new cases
    /// belong only in the catalogs above.
    static let offeredBeforeTracking: [QuickOptionItem] = [
        .addFolderContents, .alwaysOnTop, .composeName, .includeExtension,
        .watchedAlwaysOnTop,
    ]
}

/// The ordered set of items one window's quick-options bar shows. Kept
/// through the Domain's ``ItemLists`` as ``QuickOptionItem/keptName``s; the
/// order *is* the bar order (selection order — items check in at the end).
///
/// One instance per window, both hoisted to App level (like
/// ``ContentViewModel``) so the bar and the Features-pane checkboxes read and
/// write the same instance.
@MainActor
@Observable
public final class QuickOptionsSelection {
    /// Bar items, in display order. Empty is a valid choice (bar shows
    /// nothing but the gear).
    public var items: [QuickOptionItem] {
        didSet {
            guard !isRereading else { return }
            lists.keep(items.map(\.keptName), as: list)
        }
    }

    /// Everything this window's bar *can* show — also the order the hidden ones are listed in.
    public let catalog: [QuickOptionItem]

    private let list: ItemList
    private let offeredList: ItemList
    private let lists: ItemLists
    /// While ``reread()`` takes the kept list over — it comes from the store, and doesn't go back into it.
    @ObservationIgnored private var isRereading = false

    /// The main window's bar. The list it is kept as predates the two-bar
    /// split — keeping it preserves existing users' curated selection (minus
    /// any ids the catalog shrink removed, dropped on load).
    public static func manualBar(lists: ItemLists) -> QuickOptionsSelection {
        QuickOptionsSelection(list: .manualQuickOptions, offeredList: .manualQuickOptionsOffered,
                              catalog: QuickOptionItem.manualCatalog, lists: lists)
    }

    /// The Watched Folders window's bar.
    public static func watchedBar(lists: ItemLists) -> QuickOptionsSelection {
        QuickOptionsSelection(list: .watchedQuickOptions, offeredList: .watchedQuickOptionsOffered,
                              catalog: QuickOptionItem.watchedCatalog, lists: lists)
    }

    /// - Parameters:
    ///   - list: what the bar's items are kept as.
    ///   - offeredList: what the bar keeps every item it has offered as — what makes "new options default on"
    ///     distinguishable from "the user removed this one".
    ///   - catalog: the window's full catalog — the first-run default
    ///     (everything on) and the filter for stored ids that no longer apply
    ///     (removed cases, or an id belonging to the *other* window's bar).
    init(list: ItemList,
                offeredList: ItemList,
                catalog: [QuickOptionItem],
                lists: ItemLists) {
        self.catalog = catalog
        self.list = list
        self.offeredList = offeredList
        self.lists = lists
        items = Self.keptItems(list: list, offeredList: offeredList, catalog: catalog, lists: lists)
    }

    /// Takes the kept list over again — for settings replaced beneath the running app, by an import or a reset. Without
    /// it the next change would keep the old list whole over the new one.
    public func reread() {
        isRereading = true
        defer { isRereading = false }
        items = Self.keptItems(list: list, offeredList: offeredList, catalog: catalog, lists: lists)
    }

    /// The bar as it is kept, new options merged in — and the record of what has been offered brought up to date.
    private static func keptItems(list: ItemList, offeredList: ItemList, catalog: [QuickOptionItem],
                                  lists: ItemLists) -> [QuickOptionItem] {
        defer { lists.keep(catalog.map(\.keptName), as: offeredList) }
        // A kept list that can't be read shows like one never kept — the Domain writes nothing over it, nor over a
        // record of offered items that can't be read.
        guard let raw = try? lists.ids(list) else { return catalog }
        // A deliberately emptied list stays empty — the catalog default
        // is only for the key never having been written at all.
        var current = raw.compactMap(QuickOptionItem.init(keptName:))
            .filter(catalog.contains)

        // **New options default to on.** Anything in the catalog the user
        // has never been offered joins the bar; anything they've seen
        // (and possibly removed) is left exactly as they left it. For
        // installs predating this bookkeeping the record is seeded with
        // ``QuickOptionItem/offeredBeforeTracking``, so only genuinely
        // new options appear.
        let offeredRaw: [String]
        do {
            offeredRaw = try lists.ids(offeredList) ?? QuickOptionItem.offeredBeforeTracking.map(\.keptName)
        } catch {
            // A record that can't be read doesn't say which options are new. The bar stays as it was kept, and
            // nothing is written over it: an option the user took off would come back, and be kept.
            return current
        }
        let offered = Set(offeredRaw.compactMap(QuickOptionItem.init(keptName:)))
        current.append(contentsOf: catalog.filter {
            !offered.contains($0) && !current.contains($0)
        })
        // Kept right here: the offered record written on the way out means
        // an unkept merge would silently vanish next launch.
        lists.keep(current.map(\.keptName), as: list)
        return current
    }

    /// What the bar doesn't show, in catalog order.
    public var hidden: [QuickOptionItem] {
        catalog.filter { !items.contains($0) }
    }

    public func contains(_ item: QuickOptionItem) -> Bool { items.contains(item) }

    /// Adds to the end of the bar (newest goes last); no-op if already present or off-catalog.
    public func add(_ item: QuickOptionItem) {
        guard catalog.contains(item), !items.contains(item) else { return }
        items.append(item)
    }

    /// The bar's item `offset` places from `item` — one earlier (`-1`) or one later (`1`) — which a move without a
    /// pointer puts it onto (``place(_:onto:)``). `nil` at the bar's end, and for an item that isn't on the bar.
    public func neighbor(of item: QuickOptionItem, by offset: Int) -> QuickOptionItem? {
        guard let index = items.firstIndex(of: item), items.indices.contains(index + offset) else { return nil }
        return items[index + offset]
    }

    /// An item dragged onto one of the bar's items: a bar item takes that item's place (List-reorder semantics — onto
    /// the last one lands it at the very end), and a hidden one goes in at that place. Onto itself, or onto something
    /// not in the bar, nothing moves.
    public func place(_ item: QuickOptionItem, onto target: QuickOptionItem) {
        guard item != target, catalog.contains(item), let to = items.firstIndex(of: target) else { return }
        var placed = items
        if let from = placed.firstIndex(of: item) {
            placed.insert(placed.remove(at: from), at: to)
        } else {
            placed.insert(item, at: to)
        }
        // One assignment, so one write.
        items = placed
    }

    /// Takes the item off the bar; no-op (and no write) if it isn't there.
    public func remove(_ item: QuickOptionItem) {
        guard items.contains(item) else { return }
        items.removeAll { $0 == item }
    }
}
