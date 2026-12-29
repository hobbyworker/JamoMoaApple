import SwiftUI
import AppKit
import Presentation

/// Finder-style file table shared by both feature windows: one row per
/// ``ItemRow``, with metadata columns (kind, size, dates, path)
/// alongside the normalization status and per-row actions.
///
/// Built on SwiftUI `Table` (NSTableView-backed, so the tens-of-thousands-of-
/// rows smoothness the old `List` bought is preserved — row recycling, only
/// visible cells realized). The Finder-isms come native: **column widths drag-
/// resize**, **header drag reorders columns**, and **right-clicking the header
/// row** shows/hides columns via `TableColumnCustomization` — persisted per
/// window (JSON kept with `@AppStorage` under `customizationKey`, one key per
/// window so the two tables remember their own layouts). Rarely-wanted
/// columns (created/added dates, path) ship `defaultVisibility(.hidden)`;
/// Name can't be hidden and the actions column can't be resized.
///
/// **Default column order is Name, Quick Actions, then the metadata**
/// (see ``actionsColumn``) — the buttons sit where they can't scroll out
/// of reach. A stored layout wins over this, so the change is only
/// visible to a window that has never been customized.
///
/// (A hand-assembled variant with a frozen trailing actions rail was tried
/// and rejected — the native `Table` feel won; the trailing actions column
/// scrolling with the table is the accepted trade-off, mitigated at the
/// interaction level rather than the layout level.)
///
/// **Metadata comes through ``FileDetails``** — dates, sizes and kind strings,
/// which carry no normalization risk (the taboo is about *names*). Values
/// resolve lazily per visible cell (a stat-class read, same as Finder) and
/// show `--` for anything unreadable (e.g. the stale-row edge after an
/// external rename).
///
/// **Header-click sorting** is display-only:
/// `sortOrder` drives a `displayItems` copy sorted off-main (metadata sorts
/// pre-warm ``FileDetails``' sort keys first, so a 50k-row date sort doesn't
/// read files on the main thread), while conversion always executes in plan
/// order — children before parents — regardless of what the table shows
/// (the selection run re-derives order from the plan).
/// Unsorted (the initial state) *is* plan order; per Finder convention a
/// click can only toggle asc/desc, never return to unsorted. Date and size
/// columns sort descending on first click (newest/largest first), the text
/// columns ascending — Finder's defaults. The chosen sort persists per
/// window under `sortKey`.
struct NormalizationTable: View {
    let items: [ItemRow]
    let isBusy: Bool
    /// Quick options threaded from ``ContentViewModel`` — see ``PlanListView``.
    let copiesComposedName: Bool
    /// Row multi-selection, owned by the host window so its bottom bar can
    /// act on it (**Compose Selected** / **Remove Selected**).
    @Binding var selection: Set<ItemRow.ID>
    /// Per-window capabilities, **batch-shaped** (a Set per call — the quick
    /// actions pass a single id, the context menu the whole selection):
    /// `nil` hides the action (the watched window offers no convert/remove —
    /// its list mirrors the disk, and the watcher would immediately undo a
    /// decompose anyway).
    var onCompose: ((Set<ItemRow.ID>) -> Void)?
    var onDecompose: ((Set<ItemRow.ID>) -> Void)?
    var onRemove: ((Set<ItemRow.ID>) -> Void)?
    /// Makes an archive of the rows — in the context menu only.
    var onCompress: ((Set<ItemRow.ID>) -> Void)?
    /// Whether the menu offers to compress now — the window's own rule (``FileCompression/offersToCompress``).
    var offersToCompress = true
    /// Copies the rows' names — shaped by the copy options, one clipboard write.
    let onCopyNames: ([ItemRow]) -> Void
    /// Shows the rows' files in Finder, every one of them selected.
    let onReveal: ([ItemRow]) -> Void
    /// Where the metadata columns read from, and what sorting by them compares.
    let details: FileDetails
    /// The one popup every truncated label in the app expands into.
    let expansionPopup: ExpansionPopupPanel
    /// Whether the (hidden-by-default) Path column is offered at all. The
    /// watched window turns it off: its list is anchored to one folder the
    /// user picked, so every row's path is that folder — pure noise. The
    /// manual window keeps it: a drop can mix files from anywhere.
    var includesPathColumn = true
    /// Which buttons the Quick Actions column shows, in order — the user's
    /// per-window choice (``RowActionSelection``). Actions this window has no
    /// callback for are skipped defensively; the column's width is derived
    /// from what's left, so hiding a button narrows the column.
    let rowActions: [RowAction]
    /// Settings key for this window's column layout.
    let customizationKey: String
    /// Settings key for this window's chosen sort.
    let sortKey: String

    /// This window's column layout and chosen sort, kept as JSON under
    /// `customizationKey` and `sortKey`. Read in the table's first body, so
    /// the first frame already has the stored layout and sort.
    @AppStorage private var storedCustomization: Data?
    @AppStorage private var storedSortOrder: Data?
    /// What the table renders: `items` in plan order while unsorted, a
    /// sorted copy otherwise. Kept as state (not computed) so the sort —
    /// including its cache pre-warm — can run off-main.
    @State private var displayItems: [ItemRow]
    @State private var resortTask: Task<Void, Never>?

    init(
        items: [ItemRow],
        isBusy: Bool,
        offersToCompress: Bool = true,
        copiesComposedName: Bool,
        selection: Binding<Set<ItemRow.ID>>,
        onCompose: ((Set<ItemRow.ID>) -> Void)? = nil,
        onDecompose: ((Set<ItemRow.ID>) -> Void)? = nil,
        onRemove: ((Set<ItemRow.ID>) -> Void)? = nil,
        onCompress: ((Set<ItemRow.ID>) -> Void)? = nil,
        onCopyNames: @escaping ([ItemRow]) -> Void,
        onReveal: @escaping ([ItemRow]) -> Void,
        details: FileDetails,
        expansionPopup: ExpansionPopupPanel,
        includesPathColumn: Bool = true,
        rowActions: [RowAction],
        customizationKey: String,
        sortKey: String
    ) {
        self.items = items
        self.isBusy = isBusy
        self.offersToCompress = offersToCompress
        self.copiesComposedName = copiesComposedName
        self._selection = selection
        self.onCompose = onCompose
        self.onDecompose = onDecompose
        self.onRemove = onRemove
        self.onCompress = onCompress
        self.onCopyNames = onCopyNames
        self.onReveal = onReveal
        self.details = details
        self.expansionPopup = expansionPopup
        self.includesPathColumn = includesPathColumn
        self.rowActions = rowActions
        self.customizationKey = customizationKey
        self.sortKey = sortKey
        _storedCustomization = AppStorage(customizationKey)
        _storedSortOrder = AppStorage(sortKey)
        // Plan order until the first (async) sort lands — see applySort().
        _displayItems = State(initialValue: items)
    }

    var body: some View {
        table
            .alternatingRowBackgrounds(.enabled)
            // The Finder-native access paths that never scroll away:
            // right-click any row (acts on the clicked row, or the whole
            // selection when the click lands inside it), double-click
            // reveals in Finder.
            .contextMenu(forSelectionType: ItemRow.ID.self) { ids in
                contextMenuContent(for: ids)
            } primaryAction: { ids in
                revealInFinder(ids)
            }
            .onChange(of: storedSortOrder) { _, _ in
                applySort()
            }
            .onChange(of: items) { _, _ in
                applySort()
            }
            .task {
                // Apply a persisted sort on first appearance (the table
                // starts in plan order — see init).
                if !sortOrder.isEmpty { applySort() }
            }
    }

    /// Re-derives `displayItems`. The sort itself runs off-main: metadata
    /// sorts first pre-warm the cache (one `stat` per row, once), then
    /// `sorted(using:)` runs cache-hot. A newer call cancels the older one;
    /// the stale task's result is dropped at the cancellation check.
    private func applySort() {
        resortTask?.cancel()
        guard !sortOrder.isEmpty else {
            displayItems = items
            return
        }
        let snapshot = items
        let order = sortOrder
        resortTask = Task {
            let sorted = await Self.sortedOffMain(snapshot, using: order, details: details)
            guard !Task.isCancelled else { return }
            displayItems = sorted
        }
    }

    nonisolated private static func sortedOffMain(
        _ items: [ItemRow],
        using order: [ItemSortComparator],
        details: FileDetails
    ) async -> [ItemRow] {
        if order.contains(where: \.field.readsMetadata) {
            for item in items {
                if Task.isCancelled { return items }
                _ = details.sortKey(of: item)
            }
        }
        return items.sorted(using: order)
    }

    /// `TableColumnBuilder.buildIf` is macOS 14.4+, so the path column can't
    /// be a plain `if` in one builder — instead each column is a property
    /// and the two compositions differ only in including `pathColumn`
    /// (OS-version policy: same user-visible result → ship the 14.0 path
    /// only). Add a column by declaring a property and listing it in BOTH
    /// compositions.
    @ViewBuilder
    private var table: some View {
        // `.id(rowActions)` rebuilds the Table when the row-buttons
        // selection changes: NSTableView sizes its columns once, so a
        // recomputed fixed width alone doesn't reach an already-laid-out
        // column. Costs the scroll position on a change the user made
        // deliberately (and rarely) — the alternative is a stale column.
        tableBody
            .id(rowActions)
    }

    @ViewBuilder
    private var tableBody: some View {
        if includesPathColumn {
            Table(displayItems, selection: $selection, sortOrder: sortOrderBinding,
                  columnCustomization: customization) {
                nameColumn
                actionsColumn
                statusColumn
                kindColumn
                sizeColumn
                dateModifiedColumn
                dateCreatedColumn
                dateAddedColumn
                pathColumn
            }
        } else {
            Table(displayItems, selection: $selection, sortOrder: sortOrderBinding,
                  columnCustomization: customization) {
                nameColumn
                actionsColumn
                statusColumn
                kindColumn
                sizeColumn
                dateModifiedColumn
                dateCreatedColumn
                dateAddedColumn
            }
        }
    }

    // MARK: - Columns

    private var nameColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Name", sortUsing: ItemSortComparator(field: .name, order: .forward, details: details)) { item in
            NameCell(item: item, popup: expansionPopup)
        }
        .width(min: 140, ideal: 220)
        .customizationID("name")
        .disabledCustomizationBehavior(.visibility)
    }

    private var statusColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Status", sortUsing: ItemSortComparator(field: .status, order: .forward, details: details)) { item in
            StatusCell(item: item, popup: expansionPopup)
        }
        .width(min: 80, ideal: 170)
        .customizationID("status")
    }

    private var kindColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Kind", sortUsing: ItemSortComparator(field: .kind, order: .forward, details: details)) { item in
            MetadataCell(item: item, field: .kind, details: details, popup: expansionPopup)
        }
        // Min sized to the *shortest* abbreviation variants ("JPEG",
        // "텍스트") — any higher floor and the abbreviation chain's last
        // stage is unreachable (observed: the column stopped shrinking
        // while "일반 텍스트" still fit, so "텍스트" never appeared).
        .width(min: 38, ideal: 90)
        .customizationID("kind")
    }

    // Size and dates sort descending on first click (largest / newest
    // first) — Finder's convention; the declared order here is what the
    // first header click applies.

    private var sizeColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Size", sortUsing: ItemSortComparator(field: .size, order: .reverse, details: details)) { item in
            MetadataCell(item: item, field: .size, details: details, popup: expansionPopup)
        }
        .width(min: 50, ideal: 70)
        .alignment(.trailing)
        .customizationID("size")
    }

    private var dateModifiedColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Date Modified", sortUsing: ItemSortComparator(field: .dateModified, order: .reverse, details: details)) { item in
            MetadataCell(item: item, field: .modified, details: details, popup: expansionPopup)
        }
        // Min sized to the date-only stage ("2026. 5. 16.") — the same
        // reachability lesson as the kind column's floor.
        .width(min: 64, ideal: 150)
        .customizationID("dateModified")
    }

    private var dateCreatedColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Date Created", sortUsing: ItemSortComparator(field: .dateCreated, order: .reverse, details: details)) { item in
            MetadataCell(item: item, field: .created, details: details, popup: expansionPopup)
        }
        .width(min: 64, ideal: 150)
        .customizationID("dateCreated")
        .defaultVisibility(.hidden)
    }

    private var dateAddedColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Date Added", sortUsing: ItemSortComparator(field: .dateAdded, order: .reverse, details: details)) { item in
            MetadataCell(item: item, field: .added, details: details, popup: expansionPopup)
        }
        .width(min: 64, ideal: 150)
        .customizationID("dateAdded")
        .defaultVisibility(.hidden)
    }

    private var pathColumn: some TableColumnContent<ItemRow, ItemSortComparator> {
        TableColumn("Path", sortUsing: ItemSortComparator(field: .path, order: .forward, details: details)) { item in
            MetadataCell(item: item, field: .path, details: details, popup: expansionPopup)
        }
        .width(min: 100, ideal: 240)
        .customizationID("path")
        .defaultVisibility(.hidden)
    }

    /// The quick-actions column — customizable like any data column: drag
    /// its header to park it wherever it stays reachable, or hide it
    /// entirely and work through the context menu / selection bar instead.
    ///
    /// **It ships second, right after Name**, in both windows. The metadata
    /// columns push a trailing actions column off the right edge as soon as
    /// a few of them are visible, so the buttons were the first thing to
    /// scroll away — the one column the user is reaching for. Second place
    /// is the leftmost position it can take: Name has to lead, since a table
    /// whose first column isn't the item's name reads as a control panel
    /// rather than a file list.
    // Sort stays `Never` — no comparator, so the header isn't clickable.
    // Mixing it into the sortable builder is fine: `buildBlock` only
    // requires the columns to agree on RowValue, not on Sort.
    private var actionsColumn: some TableColumnContent<ItemRow, Never> {
        TableColumn("Quick Actions") { (item: ItemRow) in
            actionsCell(for: item)
        }
        .width(min: actionsWidth, max: actionsWidth)
        .customizationID("quickActions")
        // The width is *derived* from which buttons are shown, so it must
        // not be user-resized or restored from a stored layout — otherwise
        // hiding a button leaves the old width behind. Order and visibility
        // stay customizable.
        .disabledCustomizationBehavior(.resize)
    }

    // MARK: - Context menu

    @ViewBuilder
    private func contextMenuContent(for ids: Set<ItemRow.ID>) -> some View {
        let selected = items.filter { ids.contains($0.id) }
        if !selected.isEmpty {
            if let onCompose, selected.offer(.compose) {
                Button("Compose") { onCompose(ids) }
                    .disabled(isBusy)
            }
            if let onDecompose, selected.offer(.decompose) {
                Button("Decompose") { onDecompose(ids) }
                    .disabled(isBusy)
            }

            Button(copyHelp) { copyNames(of: selected) }
            Button("Show in Finder") { revealInFinder(ids) }

            if let onCompress {
                Button("Compress…") { onCompress(ids) }
                    .disabled(isBusy || !offersToCompress)
            }

            if let onRemove {
                Divider()
                Button("Remove from list") { onRemove(ids) }
                    .disabled(isBusy)
            }
        }
    }

    /// Multi-aware reveal: Finder opens with every selected item highlighted.
    private func revealInFinder(_ ids: Set<ItemRow.ID>) {
        onReveal(items.filter { ids.contains($0.id) })
    }

    /// Multi-aware copy: one clipboard write, one name per line.
    private func copyNames(of selected: [ItemRow]) {
        onCopyNames(selected)
    }

    // MARK: - Actions

    /// Sized to exactly what's shown, so hiding a button narrows the column
    /// instead of leaving a gap. The per-button widths are measured from the
    /// real controls — see ``RowAction/columnWidth``.
    ///
    /// **The header is part of "what's shown."** This column is the one
    /// pinned `min == max`, so a width that fits only the buttons leaves its
    /// title permanently clipped with no way for the user to widen it —
    /// measured: the watched window's two icons come to 44pt while
    /// the title needs 42 (ko) / 73 (en) / 86 (ja) / 82 (vi). Taking the
    /// larger of the two is what keeps a non-resizable column honest.
    private var actionsWidth: CGFloat {
        let content = rowActions.map(\.columnWidth).reduce(0, +)
        let gaps = CGFloat(max(0, rowActions.count - 1)) * Self.actionsSpacing
        return max(content + gaps, Self.actionsHeaderWidth) + Self.actionsPadding
    }

    /// What the column's own title needs, measured like everything else here.
    /// macOS draws table headers at 11pt; the extra covers the header cell's
    /// own insets.
    private static let actionsHeaderWidth: CGFloat = {
        let title = String(localized: "Quick Actions")
        let font = NSFont.systemFont(ofSize: 11)
        let text = (title as NSString).size(withAttributes: [.font: font]).width
        return (text + 10).rounded(.up)
    }()

    /// Gap between two buttons — the `HStack`'s own spacing, named so the
    /// width sum can't drift from the layout it is predicting.
    private static let actionsSpacing: CGFloat = 6

    /// Breathing room so the outer buttons don't sit flush against the column
    /// edges. Deliberately small: SwiftUI's `Table` already insets its cells,
    /// and the 12 that used to be here landed *on top of* that inset, leaving
    /// a visibly wide gutter.
    private static let actionsPadding: CGFloat = 6

    private func actionsCell(for item: ItemRow) -> some View {
        HStack(spacing: Self.actionsSpacing) {
            ForEach(rowActions) { action in
                actionButton(action, for: item)
            }
        }
    }

    @ViewBuilder
    private func actionButton(_ action: RowAction, for item: ItemRow) -> some View {
        switch action {
        case .convert:
            // One slot holds either Compose (forward) or Decompose (reverse)
            // — mutually exclusive by form, and a *fixed* width so the
            // trailing buttons line up across rows whichever one a row
            // shows. The width is measured from the two localized labels;
            // see ``RowAction/convertSlotWidth``.
            primaryAction(for: item)
                .frame(width: RowAction.convertSlotWidth)

        case .copyName:
            Button {
                copyName(of: item)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help(copyHelp)
            .accessibilityLabel(Text(copyHelp))

        case .revealInFinder:
            // Safari-downloads idiom: magnifying glass = reveal in Finder.
            Button {
                onReveal([item])
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
            .accessibilityLabel(Text("Show in Finder"))

        case .remove:
            if let onRemove {
                Button {
                    onRemove([item.id])
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove from list")
                .accessibilityLabel(Text("Remove from list"))
                .disabled(isBusy)
            }
        }
    }

    /// The convert action the row offers (``ItemRow/offeredConversion``) — or
    /// invisible space when it offers none. A failed row keeps its form, so
    /// the same button reappears for a retry.
    @ViewBuilder
    private func primaryAction(for item: ItemRow) -> some View {
        switch item.offeredConversion {
        case .compose:
            Button("Compose") { onCompose?([item.id]) }
                .controlSize(.small)
                .buttonStyle(.borderedProminent)
                .disabled(isBusy)
                .help("Compose")
        case .decompose:
            if let onDecompose {
                Button("Decompose") { onDecompose([item.id]) }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .disabled(isBusy)
                    .help("Decompose")
            } else {
                Color.clear
            }
        case nil:
            Color.clear
        }
    }

    private var copyHelp: LocalizedStringKey {
        copiesComposedName ? "Copy composed name" : "Copy name as on disk"
    }

    private func copyName(of item: ItemRow) {
        onCopyNames([item])
    }

    // MARK: - Customization persistence

    /// The column layout the table draws and changes — `TableColumnCustomization`
    /// is `Codable`, and a JSON blob per window is the whole persistence story.
    /// A blob that doesn't decode reads as the default layout; a layout that
    /// doesn't encode leaves the stored one alone. (Deliberately not among
    /// the state a settings export carries — column layout is view state,
    /// like window frames.)
    private var customization: Binding<TableColumnCustomization<ItemRow>> {
        Binding(
            get: {
                storedCustomization.flatMap {
                    try? JSONDecoder().decode(TableColumnCustomization<ItemRow>.self, from: $0)
                } ?? TableColumnCustomization<ItemRow>()
            },
            set: { newValue in
                if let data = try? JSONEncoder().encode(newValue) { storedCustomization = data }
            })
    }

    // MARK: - Sort persistence

    /// Storage shape for one comparator — `ItemSortComparator` itself stays
    /// Codable-free (SortOrder's own Codable form is an implementation
    /// detail not worth depending on for a stored blob).
    private struct StoredSort: Codable {
        var field: String
        var ascending: Bool
    }

    /// The chosen sort, as kept — empty when none is (plan order). Entries
    /// naming a field this build doesn't have are dropped.
    private var sortOrder: [ItemSortComparator] {
        guard let data = storedSortOrder,
              let stored = try? JSONDecoder().decode([StoredSort].self, from: data)
        else { return [] }
        return stored.compactMap { entry in
            guard let field = ItemSortComparator.Field(keptName: entry.field) else { return nil }
            return ItemSortComparator(field: field, order: entry.ascending ? .forward : .reverse,
                                      details: details)
        }
    }

    /// The header clicks' way in: a new sort is kept, and keeping it re-sorts
    /// (`onChange(of: storedSortOrder)`).
    private var sortOrderBinding: Binding<[ItemSortComparator]> {
        Binding(
            get: { sortOrder },
            set: { newValue in
                let stored = newValue.map {
                    StoredSort(field: $0.field.keptName, ascending: $0.order == .forward)
                }
                if let data = try? JSONEncoder().encode(stored) { storedSortOrder = data }
            })
    }
}

// MARK: - Expanding labels (Finder-style truncation handling)

/// A single-line truncating label that shows its full text as an **expansion
/// tooltip** — the in-place bordered popup Finder uses for long names —
/// when, and only when, the text is actually truncated. This is an
/// AppKit-only capability (`NSControl.allowsExpansionToolTips`; SwiftUI
/// `Text` has no equivalent), hence the `NSTextField` wrapper. Expansion
/// tips ride the system tooltip machinery, so the app-active-only rule and
/// the registered 250ms delay apply unchanged.
private struct ExpandingLabel: NSViewRepresentable {
    let text: String
    /// `text`, scalar for scalar. A label whose values equal the last ones isn't updated, and `String ==` takes a name
    /// and its other form for equal: without this the field would go on holding — and telling whatever reads its
    /// value — the form the name had when the row was made.
    private let scalars: [Unicode.Scalar]
    /// Where the full text shows when the label is truncated.
    let popup: ExpansionPopupPanel
    var truncation: NSLineBreakMode
    var font: NSFont
    var color: NSColor
    var alignment: NSTextAlignment
    /// Optional Finder-style abbreviation chain (longest first — see
    /// ``KindAbbreviation``): the label displays the longest variant that
    /// fits its current width and only ellipsizes inside the last one.
    var variants: [String]?

    init(text: String, popup: ExpansionPopupPanel, truncation: NSLineBreakMode = .byTruncatingTail,
         font: NSFont = .systemFont(ofSize: NSFont.systemFontSize), color: NSColor = .labelColor,
         alignment: NSTextAlignment = .natural, variants: [String]? = nil) {
        self.text = text
        scalars = Array(text.unicodeScalars)
        self.popup = popup
        self.truncation = truncation
        self.font = font
        self.color = color
        self.alignment = alignment
        self.variants = variants
    }

    func makeNSView(context: Context) -> ExpansionTextField {
        let label = ExpansionTextField(labelWithString: text)
        // Deliberately NOT `allowsExpansionToolTips` — the label draws its
        // own expansion popup (see ``ExpansionTextField``); leaving the
        // system one on would double-present while the app is active.
        label.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        // Truncate inside whatever width the column grants instead of
        // pushing the layout wide.
        label.setContentCompressionResistancePriority(.init(10), for: .horizontal)
        apply(to: label)
        return label
    }

    func updateNSView(_ label: ExpansionTextField, context: Context) {
        apply(to: label)
    }

    private func apply(to label: ExpansionTextField) {
        label.popup = popup
        label.lineBreakMode = truncation
        label.font = font
        label.textColor = color
        label.alignment = alignment
        // After the font — variant fitting measures with it.
        label.configure(text: text, variants: variants)
    }

    /// `NSTextField` with a **self-managed** Finder-style expansion popup.
    ///
    /// The system route (`allowsExpansionToolTips`) was abandoned after a
    /// day of tracing: AppKit arms it by snapshotting
    /// `expansionFrame` per view during private tooltip-manager scans, and a
    /// SwiftUI-Table column resize recreates the cell views *after* the
    /// post-resize scan — so labels get snapshotted at pre-layout widths as
    /// "no expansion needed" and the manager never re-queries them (public
    /// nudges — `updateTrackingAreas`, `removeAllToolTips`, flag toggles,
    /// selection re-application — all failed to trigger a re-scan; only a
    /// real selection *change* did). This implementation has no arming step
    /// to wedge: its own `NSTrackingArea` (`.inVisibleRect`, so geometry
    /// changes track automatically) detects hover, truncation is evaluated
    /// **live** at hover time via `expansionFrame`, and
    /// ``ExpansionPopupPanel`` draws the full text in place. Matches system
    /// behavior: active app only (`.activeInActiveApp`, the Finder rule),
    /// 250ms delay (the registered `NSInitialToolTipDelay`), shows only when
    /// actually truncated.
    final class ExpansionTextField: NSTextField {
        /// Set by the label before the field is shown.
        var popup: ExpansionPopupPanel?
        private var hoverArea: NSTrackingArea?
        private var pendingShow: Task<Void, Never>?
        /// Longest-first display candidates; single-element for plain labels.
        private var variantChain: [String] = []

        /// Stores the content and picks the widest variant that fits the
        /// current width (re-run on every frame change). The expansion popup
        /// keeps working on the *displayed* variant — Finder semantics:
        /// "Ke…ote" expands to "Keynote", not to "Keynote 문서".
        func configure(text: String, variants: [String]?) {
            variantChain = variants ?? [text]
            chooseVariant()
        }

        private func chooseVariant() {
            guard !variantChain.isEmpty else { return }
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize),
            ]
            // Conservative margin: raw glyph measurement misses the label
            // cell's own horizontal padding, and a variant that "fit" by
            // text width but not in the cell rendered as an in-between
            // ellipsis ("JPEG 이…") that Finder never shows — a shorter
            // variant must take over *before* the longer one would clip.
            // Ellipsis remains legitimate only inside the final variant
            // ("Ke…ote").
            let available = bounds.width - 7
            let chosen = variantChain.first {
                ($0 as NSString).size(withAttributes: attributes).width <= available
            } ?? variantChain[variantChain.count - 1]
            // By scalars: `String !=` is canonical equivalence, and a name that was just composed or decomposed
            // would count as the one already shown — what reads the field's value would go on getting the old form.
            if !stringValue.unicodeScalars.elementsEqual(chosen.unicodeScalars) {
                stringValue = chosen
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverArea {
                removeTrackingArea(hoverArea)
            }
            let area = NSTrackingArea(
                rect: .zero,
                options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(area)
            hoverArea = area
        }

        override func mouseEntered(with event: NSEvent) {
            super.mouseEntered(with: event)
            pendingShow?.cancel()
            pendingShow = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.showExpansionIfTruncated()
            }
        }

        override func mouseExited(with event: NSEvent) {
            super.mouseExited(with: event)
            dismissExpansion()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                dismissExpansion()
            }
        }

        override func setFrameSize(_ newSize: NSSize) {
            let changed = newSize != frame.size
            super.setFrameSize(newSize)
            if changed {
                // Geometry moved under a visible popup (column resize,
                // scroll relayout) — its position is stale, drop it.
                dismissExpansion()
                // And the width may now fit a longer (or need a shorter)
                // abbreviation variant.
                chooseVariant()
            }
        }

        private func showExpansionIfTruncated() {
            guard let window else { return }
            // Live truncation check — the whole point: no cached snapshot.
            // `expansionFrame` returns the rect the full text needs, in view
            // coordinates, or `.zero` when nothing is clipped.
            let expansion = cell?.expansionFrame(withFrame: bounds, in: self) ?? .zero
            guard expansion != .zero else { return }
            let windowRect = convert(expansion, to: nil)
            let screenRect = window.convertToScreen(windowRect)
            popup?.show(
                text: stringValue,
                font: font,
                color: textColor ?? .labelColor,
                over: screenRect,
                owner: self
            )
        }

        private func dismissExpansion() {
            pendingShow?.cancel()
            pendingShow = nil
            popup?.hide(owner: self)
        }
    }
}

/// The one in-place expansion popup the whole app shares — the Finder look:
/// the untruncated text drawn at the cell's own position in the cell's own
/// font, in a thin-bordered box that extends over the neighboring columns.
/// Non-activating and mouse-transparent, so it neither steals focus nor
/// blocks the rows under it.
///
/// The composition root makes the one instance and both windows' tables get
/// it. Its window is made the first time it shows — the app is only being
/// put together when the instance is.
@MainActor
final class ExpansionPopupPanel {
    private var parts: (panel: NSPanel, label: NSTextField, box: NSBox)?
    /// A late `hide` from a recycled label must not kill a newer popup.
    private var ownerID: ObjectIdentifier?

    init() {}

    private func madeParts() -> (panel: NSPanel, label: NSTextField, box: NSBox) {
        if let parts { return parts }
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byClipping

        let box = NSBox()
        box.boxType = .custom
        box.fillColor = .textBackgroundColor
        box.borderColor = .tertiaryLabelColor
        box.borderWidth = 1
        box.cornerRadius = 2
        box.contentViewMargins = NSSize(width: 4, height: 2)
        box.contentView = label

        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        panel.contentView = box
        parts = (panel, label, box)
        return (panel, label, box)
    }

    /// `screenRect` is the label's expansion frame in screen coordinates —
    /// the popup's *text* lands exactly on the cell text's position, with
    /// the box's margins hanging around it, clamped to the screen edge.
    func show(text: String, font: NSFont?, color: NSColor, over screenRect: NSRect, owner: AnyObject) {
        let (panel, label, box) = madeParts()
        ownerID = ObjectIdentifier(owner)
        label.stringValue = text
        label.font = font
        label.textColor = color

        let margins = box.contentViewMargins
        var frame = NSRect(
            x: screenRect.minX - margins.width - 1,
            y: screenRect.minY - margins.height - 1,
            width: screenRect.width + (margins.width + 1) * 2,
            height: screenRect.height + (margins.height + 1) * 2
        )
        if let screen = NSScreen.screens.first(where: { $0.frame.intersects(frame) }) {
            frame.origin.x = min(frame.origin.x, screen.visibleFrame.maxX - frame.width)
        }
        panel.setFrame(frame, display: false)
        panel.orderFrontRegardless()
    }

    func hide(owner: AnyObject) {
        guard ownerID == ObjectIdentifier(owner) else { return }
        ownerID = nil
        parts?.panel.orderOut(nil)
    }
}

// MARK: - Cells

/// Icon + the name currently on disk (NFC when composed, NFD when
/// decomposed), as Finder shows it. A truncated name expands in place on
/// hover, Finder-style (see ``ExpandingLabel``).
private struct NameCell: View {
    let item: ItemRow
    let popup: ExpansionPopupPanel

    var body: some View {
        HStack(spacing: 8) {
            // The Kind column says it, in words — a symbol's own name is of the drawing ("Move" for the folder).
            Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            ExpandingLabel(text: item.shownName, popup: popup, truncation: .byTruncatingMiddle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The normalization state — failure message, spelled-out decomposition with
/// a per-script count, composed check, or the muted "plain". A name whose
/// volume decides its form says that instead of "decomposed" — muted, like
/// "plain": there the form read isn't the app's to change. The spelled-out
/// jamo run is exactly what gets cut off in a narrow column, so the text
/// expands in place on hover like the name does.
private struct StatusCell: View {
    let item: ItemRow
    let popup: ExpansionPopupPanel

    var body: some View {
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.caption)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            ExpandingLabel(text: fullText,
                           popup: popup,
                           font: .systemFont(ofSize: 10),
                           color: nsColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What the cell says in place of the form read — where the row's volume decides the form.
    private var saidInPlace: KeptForm? {
        item.keptForm.flatMap { $0.replacesFormRead ? $0 : nil }
    }

    private var symbol: String? {
        if item.failure != nil { return "exclamationmark.triangle.fill" }
        // No check where the cell says the form can't be read: nothing there is known to be done.
        if saidInPlace != nil { return nil }
        switch item.state {
        case .composed:              return "checkmark"
        case .decomposed, .neutral:  return nil
        }
    }

    private var color: Color {
        if item.failure != nil { return .red }
        if saidInPlace != nil { return .secondary }
        switch item.state {
        case .decomposed: return .orange
        case .composed:   return .green
        case .neutral:    return .secondary
        }
    }

    private var nsColor: NSColor {
        if item.failure != nil { return .systemRed }
        if saidInPlace != nil { return .secondaryLabelColor }
        switch item.state {
        case .decomposed: return .systemOrange
        case .composed:   return .systemGreen
        case .neutral:    return .secondaryLabelColor
        }
    }

    /// The rendered string, built through `String(localized:)` against the
    /// same catalog keys the old `Text` interpolations resolved.
    private var fullText: String {
        // The reason, inside the table's own words: "Failed — …".
        if let failure = item.failure { return String(localized: "Failed — \(failure.text)") }
        switch saidInPlace {
        case .storedComposed:
            return String(localized: "Stored form unknown")
        case .storedDecomposed, .unsafeToRename:
            return String(localized: "Can't be composed on this volume")
        case .spellingsApart, nil:
            break
        }
        switch item.state {
        case .decomposed:
            guard let d = item.decomposition else {
                return String(localized: "Decomposed")
            }
            switch d.script {
            case .hangul:
                return String(localized: "Decomposed · \(d.spelledOut) (\(d.count) jamo)")
            case .kana:
                return String(localized: "Decomposed · \(d.spelledOut) (\(d.count) sound mark(s))")
            case .latinDiacritic:
                return String(localized: "Decomposed · \(d.spelledOut) (\(d.count) diacritic(s))")
            }
        case .composed:
            return String(localized: "Composed")
        case .neutral:
            return String(localized: "Plain")
        }
    }
}

/// One lazily-resolved metadata value. Resolution is a stat-class syscall per
/// visible cell (Finder does the same); `task(id:)` re-resolves when the row's
/// URL changes (e.g. after a rename rebases it).
private struct MetadataCell: View {
    // `nonisolated` so the synthesized Equatable is usable from the
    // nonisolated `resolve` (default actor isolation would pin it to Main).
    nonisolated enum Field {
        case kind, size, created, modified, added, path
    }

    let item: ItemRow
    let field: Field
    let details: FileDetails
    let popup: ExpansionPopupPanel

    @State private var text = ""
    /// Finder-style abbreviation chain — kinds drop generic words, dates
    /// step down in format verbosity (``KindAbbreviation`` /
    /// ``FileDetails/dateVariants(of:)``); `nil` for size/path.
    @State private var variants: [String]?

    var body: some View {
        ExpandingLabel(text: text,
                       popup: popup,
                       truncation: field == .path ? .byTruncatingMiddle : .byTruncatingTail,
                       font: .systemFont(ofSize: 10),
                       color: .secondaryLabelColor,
                       alignment: field == .size ? .right : .natural,
                       variants: variants)
            .frame(maxWidth: .infinity,
                   alignment: field == .size ? .trailing : .leading)
            .task(id: item.url) {
                let resolved = Self.resolveVariants(field, for: item, details: details)
                text = resolved[0]
                variants = resolved.count > 1 ? resolved : nil
            }
    }

    /// Longest-first display candidates for the field; single-element for
    /// values with no abbreviation story (size, path, unreadable).
    nonisolated private static func resolveVariants(_ field: Field, for item: ItemRow, details: FileDetails) -> [String] {
        // The path needs no disk access; everything else does.
        if field == .path {
            return [item.folderPath]
        }

        guard let values = details.current(of: item) else {
            return ["--"]
        }

        switch field {
        case .kind:
            return KindAbbreviation.variants(of: values.kind ?? "--")
        case .size:
            // No size — a folder, as Finder shows it — is "--".
            return [values.size.map(details.sizeText) ?? "--"]
        case .created:
            return values.created.map(details.dateVariants(of:)) ?? ["--"]
        case .modified:
            return values.modified.map(details.dateVariants(of:)) ?? ["--"]
        case .added:
            return values.added.map(details.dateVariants(of:)) ?? ["--"]
        case .path:
            return [] // handled above
        }
    }
}
