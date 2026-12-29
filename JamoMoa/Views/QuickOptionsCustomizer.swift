import SwiftUI
import UniformTypeIdentifiers
import Presentation

/// The quick-options configurator panel, opened from the **Customize Quick
/// Options…** button in a Features tab (one per feature window, each handed
/// its own selection — which knows its window's catalog). Presented as a sheet — the macOS
/// "Customize Toolbar…" shape — so it reads as its own surface instead of
/// blending into the settings form the way the old checkbox rows did
/// (they looked identical to the feature toggles right above them).
///
/// Two zones: **top** = options shown in the window's bar, in bar order;
/// **bottom** = options hidden from it. Movement is **live-reorder**: the
/// drag doesn't drop-then-move, it rearranges *while hovering*
/// (`DropDelegate.dropEntered` + `withAnimation`), the same feel as List's
/// native reorder — dragging over a row takes that row's place (so dragging
/// onto the last row lands the item at the very bottom, which a plain
/// insert-before scheme couldn't do), and entering the other zone moves the
/// item across immediately. The +/− buttons remain as the non-drag path.
///
/// Both zones are **fixed to the full catalog's height**, so items moving
/// between them never change a zone's size — the sheet's frame is constant
/// no matter how the items are split (a self-resizing settings sheet reads
/// as glitchy). The spare rows double as the empty-zone drop area.
struct QuickOptionsCustomizer: View {
    /// This window's bar: what it shows, what it hides (in catalog order —
    /// the bottom zone's), and the full catalog the zones are sized for.
    var selection: QuickOptionsSelection

    @Environment(\.dismiss) private var dismiss

    /// The item currently being dragged, captured at `onDrag`. The payload
    /// `NSItemProvider` exists only to satisfy the drag system — all
    /// decisions read this state. (A drag cancelled outside the sheet leaves
    /// it set until the next drag starts; harmless, see the delegate.)
    @State private var draggedItem: QuickOptionItem?

    @AppStorage(QuickOptionsBarDisplay.alwaysShowsSectionKey)
    private var alwaysShowsSection = QuickOptionsBarDisplay.alwaysShowsSectionDefault

    /// Two text lines per row (title + its section caption).
    private static let rowHeight: CGFloat = 44
    private static let rowSpacing: CGFloat = 1

    /// One zone's content height — sized for the *whole* catalog so the two
    /// zones (and therefore the sheet) keep a constant frame however the
    /// items are currently split between them.
    private var zoneContentHeight: CGFloat {
        let count = selection.catalog.count
        return CGFloat(count) * Self.rowHeight
            + CGFloat(max(0, count - 1)) * Self.rowSpacing
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()

            VStack(alignment: .leading, spacing: 16) {
                zone(
                    title: "Shown in the bar",
                    emptyText: "Drag options here to show them in the bar",
                    isEmpty: selection.items.isEmpty,
                    rows: barRows
                )
                .onDrop(of: [UTType.plainText],
                        delegate: makeDelegate(target: nil, isBarZone: true))

                zone(
                    title: "Not shown",
                    emptyText: "Everything is shown in the bar",
                    isEmpty: selection.hidden.isEmpty,
                    rows: hiddenRows
                )
                .onDrop(of: [UTType.plainText],
                        delegate: makeDelegate(target: nil, isBarZone: false))

                // Display option: pins the bar rows' section captions visible
                // instead of hover-only. Global across both windows' bars (one
                // display taste, not per-window).
                Toggle("Always show sections", isOn: $alwaysShowsSection)
                    .toggleStyle(.checkbox)
                    .help("When on, each row's section (e.g. Window) stays visible. When off, it appears only while you hover the row.")

                Text("Drag to reorder or move between sections.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .frame(width: 420)
    }

    private var header: some View {
        HStack {
            Text("Quick Options")
                .font(.title3.weight(.semibold))
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Zones

    @ViewBuilder
    private var barRows: some View {
        ForEach(selection.items) { item in
            row(item, inBar: true)
        }
    }

    @ViewBuilder
    private var hiddenRows: some View {
        ForEach(selection.hidden) { item in
            row(item, inBar: false)
        }
    }

    private func zone(
        title: LocalizedStringKey,
        emptyText: LocalizedStringKey,
        isEmpty: Bool,
        rows: some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(spacing: Self.rowSpacing) {
                rows
                if isEmpty {
                    Text(emptyText)
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // Top-aligned inside the fixed frame — the unoccupied remainder
            // is the zone-background drop area handled by the zone delegate.
            .frame(height: zoneContentHeight, alignment: .top)
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color(nsColor: .quaternarySystemFill))
            )
        }
    }

    private func row(_ item: QuickOptionItem, inBar: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .font(.caption)
                .accessibilityHidden(true)
            // Section caption *under* the title, always visible — the
            // customizer is exactly where "where does this option live?"
            // matters, so no hover-gating here (matches the old
            // configurator's rows).
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                QuickOptionSectionLabel(item: item)
            }
            Spacer(minLength: 8)
            if inBar {
                Button {
                    withAnimation { selection.remove(item) }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove from the bar")
                .accessibilityLabel(Text("Remove from the bar"))
            } else {
                Button {
                    withAnimation { selection.add(item) }
                } label: {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Add to the bar")
                .accessibilityLabel(Text("Add to the bar"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Self.rowHeight)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.6))
        .contentShape(Rectangle())
        .opacity(draggedItem == item ? 0.4 : 1)
        .onDrag {
            draggedItem = item
            return NSItemProvider(object: item.keptName as NSString)
        }
        .onDrop(of: [UTType.plainText],
                delegate: makeDelegate(target: item, isBarZone: inBar))
        // One element a row — which option the button is about, and the drag's reorder without a pointer.
        .accessibilityElement(children: .combine)
        .spokenMoves(earlier: move(item, by: -1), later: move(item, by: 1))
    }

    /// Onto the bar's item `offset` places away, or `nil` where there is none.
    private func move(_ item: QuickOptionItem, by offset: Int) -> (() -> Void)? {
        selection.neighbor(of: item, by: offset).map { target in
            { withAnimation { selection.place(item, onto: target) } }
        }
    }

    private func makeDelegate(target: QuickOptionItem?, isBarZone: Bool) -> OptionDropDelegate {
        OptionDropDelegate(target: target,
                           isBarZone: isBarZone,
                           selection: selection,
                           draggedItem: $draggedItem)
    }
}

/// Live-reorder drop routing. `dropEntered` does all the moving (animated),
/// so by the time the user lets go the layout already *is* the result —
/// `performDrop` only clears the drag state.
private struct OptionDropDelegate: DropDelegate {
    /// Row under the pointer, or `nil` for a zone's background area.
    let target: QuickOptionItem?
    let isBarZone: Bool
    let selection: QuickOptionsSelection
    @Binding var draggedItem: QuickOptionItem?

    /// Only drags that started on one of our rows move anything — a stray
    /// text drag from another app has no `draggedItem` and is refused.
    func validateDrop(info: DropInfo) -> Bool {
        draggedItem != nil
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    /// Where the item goes is the selection's to decide (``QuickOptionsSelection/place(_:onto:)``); this only says
    /// which zone and row the pointer is over, and animates the change.
    func dropEntered(info: DropInfo) {
        guard let dragged = draggedItem else { return }

        if isBarZone {
            if let target {
                // Onto a bar row: a reorder, or a hidden item crossing in
                // straight to that position.
                withAnimation { selection.place(dragged, onto: target) }
            } else {
                // Zone background: appended when crossing in. An in-bar item
                // brushing the background while reordering stays put — `add`
                // leaves an item already in the bar where it is.
                withAnimation { selection.add(dragged) }
            }
        } else {
            // Anywhere in the hidden zone (row or background) hides the item.
            withAnimation { selection.remove(dragged) }
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedItem = nil
        return true
    }
}
