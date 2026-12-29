import Domain
import Foundation
import Observation

/// One button in a table row's **빠른 실행 (Quick Actions)** column. The user
/// picks which of these appear and in what order, per window — the column
/// itself is hide/move-able as a *column*; this makes its contents
/// configurable too.
///
/// ``keptName`` is the id ``RowActionSelection`` keeps. Which cases a window offers is its catalog:
/// the watched window has no convert/remove (its list mirrors the disk), so
/// those two simply aren't in ``watchedCatalog``.
public enum RowAction: KeptChoice, Identifiable, Sendable {
    /// The one mutually-exclusive slot that shows Compose *or* Decompose
    /// depending on the row's form (see `NormalizationTable.primaryAction`).
    case convert
    case copyName
    case revealInFinder
    case remove

    public var id: Self { self }

    public var keptName: String {
        switch self {
        case .convert: "convert"
        case .copyName: "copyName"
        case .revealInFinder: "revealInFinder"
        case .remove: "remove"
        }
    }

    /// What the Manual Convert window's rows can offer, in default order.
    static let manualCatalog: [RowAction] = [.convert, .copyName, .revealInFinder, .remove]

    /// The Watched Folders window's — copy and reveal only: the list mirrors
    /// the disk, and the watcher would re-compose a decompose immediately.
    static let watchedCatalog: [RowAction] = [.copyName, .revealInFinder]
}

/// Which row actions one window shows, in row order. Kept through the
/// Domain's ``ItemLists`` as ``RowAction/keptName``s, one list per window.
///
/// **Invariant: never empty.** A row with no buttons at all would look
/// broken, so ``hide(_:)`` refuses the last visible action and a stored list
/// that filters down to nothing falls back to the whole catalog. (This is
/// the one difference from ``QuickOptionsSelection``, where an empty bar is
/// a legitimate choice.)
///
/// One instance per window, hoisted to App level like ``QuickOptionsSelection``
/// so the window's table, its quick-options bar, and the Settings ▸ Features
/// tab all drive the same list.
@MainActor
@Observable
public final class RowActionSelection {
    /// Visible actions, in row order.
    public private(set) var items: [RowAction] {
        didSet {
            guard !isRereading else { return }
            lists.keep(items.map(\.keptName), as: list)
        }
    }

    /// Everything this window *could* show — also the hidden zone's order.
    let catalog: [RowAction]

    private let list: ItemList
    private let lists: ItemLists
    /// While ``reread()`` takes the kept list over — it comes from the store, and doesn't go back into it.
    @ObservationIgnored private var isRereading = false

    public static func manual(lists: ItemLists) -> RowActionSelection {
        RowActionSelection(list: .manualRowActions, catalog: RowAction.manualCatalog, lists: lists)
    }

    public static func watched(lists: ItemLists) -> RowActionSelection {
        RowActionSelection(list: .watchedRowActions, catalog: RowAction.watchedCatalog, lists: lists)
    }

    init(list: ItemList,
                catalog: [RowAction],
                lists: ItemLists) {
        self.list = list
        self.catalog = catalog
        self.lists = lists
        items = Self.keptItems(list: list, catalog: catalog, lists: lists)
    }

    /// Takes the kept list over again — for settings replaced beneath the running app, by an import or a reset. Without
    /// it the next change would keep the old list whole over the new one.
    public func reread() {
        isRereading = true
        defer { isRereading = false }
        items = Self.keptItems(list: list, catalog: catalog, lists: lists)
    }

    private static func keptItems(list: ItemList, catalog: [RowAction], lists: ItemLists) -> [RowAction] {
        // A kept list that can't be read shows like one never kept — the Domain writes nothing over it.
        let stored = (try? lists.ids(list))?
            .compactMap(RowAction.init(keptName:))
            .filter(catalog.contains)
        // Unwritten key, unknown ids only, or a list that somehow emptied →
        // the full catalog. Unlike the quick-options bar, "nothing" is not a
        // state a row is allowed to be in.
        guard let stored, !stored.isEmpty else { return catalog }
        return stored
    }

    public var hidden: [RowAction] {
        catalog.filter { !items.contains($0) }
    }

    public func contains(_ action: RowAction) -> Bool { items.contains(action) }

    /// Whether hiding this action is allowed — false for the last one left.
    func canHide(_ action: RowAction) -> Bool {
        !(items.count <= 1 && items.contains(action))
    }

    /// Appends to the end of the row; no-op if already shown or off-catalog.
    func show(_ action: RowAction) {
        guard catalog.contains(action), !items.contains(action) else { return }
        items.append(action)
    }

    /// Shows at a specific position — the drag-in-from-hidden path.
    func show(_ action: RowAction, at index: Int) {
        guard catalog.contains(action), !items.contains(action) else { return }
        items.insert(action, at: min(max(0, index), items.count))
    }

    /// Takes the action off the row; no-op (and no write) if it isn't shown or is the last one left.
    public func hide(_ action: RowAction) {
        guard items.contains(action), canHide(action) else { return }
        items.removeAll { $0 == action }
    }

    public func toggle(_ action: RowAction) {
        if items.contains(action) {
            hide(action)
        } else {
            show(action)
        }
    }

    /// The shown action `offset` places from `action` — one earlier (`-1`) or one later (`1`) — which a move without a
    /// pointer puts it onto (``place(_:onto:)``). `nil` at the row's end, and for an action that isn't shown.
    public func neighbor(of action: RowAction, by offset: Int) -> RowAction? {
        guard let index = items.firstIndex(of: action), items.indices.contains(index + offset) else { return nil }
        return items[index + offset]
    }

    /// An action dragged onto one of the row's chips: a shown one takes that chip's place (``move(_:onto:)``), and a
    /// hidden one is shown there (``show(_:at:)``). Onto itself, or onto a chip not in the row, nothing moves.
    public func place(_ action: RowAction, onto target: RowAction) {
        if items.contains(action) {
            move(action, onto: target)
        } else if let index = items.firstIndex(of: target) {
            show(action, at: index)
        }
    }

    /// Moves `action` into `target`'s slot (List-reorder semantics — the
    /// dragged chip takes the hovered chip's place).
    func move(_ action: RowAction, onto target: RowAction) {
        guard action != target,
              let from = items.firstIndex(of: action),
              let to = items.firstIndex(of: target) else { return }
        // The dragged chip lands in the hovered chip's slot — what SwiftUI's `move(fromOffsets:toOffset:)` does
        // with `to + 1` going forward and `to` going back, written without SwiftUI. One assignment, so one write.
        var reordered = items
        reordered.insert(reordered.remove(at: from), at: to)
        items = reordered
    }
}
