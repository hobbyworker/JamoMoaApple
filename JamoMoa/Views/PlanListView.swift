import SwiftUI
import Presentation

/// The reviewable list of items in a ``ReviewList`` — a thin wrapper
/// keeping `ContentView`'s call site stable around the shared Finder-style
/// ``NormalizationTable`` (one row per file/folder with metadata columns and
/// the per-item convert / copy / reveal / remove controls).
///
/// History note: this was a `List` of custom rows (and before that a
/// `ScrollView` + `LazyVStack`, replaced for large-drop smoothness); the
/// move to `Table` keeps the same NSTableView-backed row recycling, so tens
/// of thousands of rows still scroll clean. Display order is plan order on
/// purpose — children before parents, the order conversion applies.
struct PlanListView: View {
    let plan: ReviewList
    let isBusy: Bool
    /// Whether the rows' menu offers to compress now (``FileCompression/offersToCompress``).
    let offersToCompress: Bool
    /// Quick option: when on, copies take the NFC form; when off, the on-disk
    /// name as-is — what the copy button's tooltip says.
    let copiesComposedName: Bool
    /// Row multi-selection, owned by ``ContentView`` so its bottom bar can
    /// act on it.
    @Binding var selection: Set<ItemRow.ID>
    /// Batch-shaped: the table's quick actions pass one id, its context menu
    /// the whole right-clicked selection.
    let onCompose: (Set<ItemRow.ID>) -> Void
    let onDecompose: (Set<ItemRow.ID>) -> Void
    let onRemove: (Set<ItemRow.ID>) -> Void
    let onCompress: (Set<ItemRow.ID>) -> Void
    let onCopyNames: ([ItemRow]) -> Void
    let onReveal: ([ItemRow]) -> Void
    let details: FileDetails
    let expansionPopup: ExpansionPopupPanel
    /// Which quick-action buttons this window's rows show, in order.
    let rowActions: [RowAction]

    var body: some View {
        NormalizationTable(
            items: plan.items,
            isBusy: isBusy,
            offersToCompress: offersToCompress,
            copiesComposedName: copiesComposedName,
            selection: $selection,
            onCompose: onCompose,
            onDecompose: onDecompose,
            onRemove: onRemove,
            onCompress: onCompress,
            onCopyNames: onCopyNames,
            onReveal: onReveal,
            details: details,
            expansionPopup: expansionPopup,
            rowActions: rowActions,
            customizationKey: "table.columns.manual",
            sortKey: "table.sort.manual"
        )
    }
}
