import Presentation
import SwiftUI
import UniformTypeIdentifiers

/// The compact editor for one window's row actions — a horizontal strip of
/// chips: shown actions first in row order, then (after a divider) the
/// hidden ones, dimmed.
///
/// **One view, two homes**: it is sized to sit in a ``QuickOptionsBar`` row
/// next to checkbox options *and* in a Features-tab `Form` section, so the
/// layout is a single line of small chips rather than the two-zone sheet
/// ``QuickOptionsCustomizer`` uses. Because it doubles as a live preview of
/// the column, the chips carry the same glyphs the row draws.
///
/// - **Click** toggles a chip between shown and hidden (the last shown one
///   is refused — a row must keep at least one button).
/// - **Drag** reorders within the shown group, and can also drag a hidden
///   chip straight into a position, or a shown chip onto a hidden one to
///   hide it. Live-reorder, same `dropEntered` feel as the quick-options
///   customizer.
struct RowActionsEditor: View {
    var selection: RowActionSelection
    /// Leading label — the bar passes one (every other bar row is a labeled
    /// checkbox, so a bare icon strip would read as orphaned); the Settings
    /// section header already names it, so there it stays `nil`.
    var label: LocalizedStringKey?
    /// The copy quick option, threaded in only so the copy chip's tooltip
    /// matches the row button's current wording ("Copy composed name" vs
    /// "Copy name as on disk").
    var copiesComposedName: Bool

    @State private var draggedAction: RowAction?

    var body: some View {
        HStack(spacing: 6) {
            if let label {
                Text(label)
                    .padding(.trailing, 2)
            }

            ForEach(selection.items) { action in
                chip(action, isShown: true)
            }

            if !selection.hidden.isEmpty {
                // Hand-drawn rather than `Divider()`: the system separator is
                // too faint here to read as the shown/hidden boundary. A label
                // color keeps it visible in both appearances, where a fixed
                // gray wouldn't be.
                Rectangle()
                    .fill(Color(nsColor: .secondaryLabelColor))
                    .frame(width: 1, height: 16)
                    .padding(.horizontal, 3)
                ForEach(selection.hidden) { action in
                    chip(action, isShown: false)
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: selection.items)
    }

    private func chip(_ action: RowAction, isShown: Bool) -> some View {
        Button {
            withAnimation { selection.toggle(action) }
        } label: {
            Image(systemName: action.symbol)
                .font(.callout)
                .foregroundStyle(isShown ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 26, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isShown
                              ? Color(nsColor: .quaternarySystemFill)
                              : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor),
                                      style: StrokeStyle(lineWidth: 1, dash: isShown ? [] : [2, 2]))
                        .opacity(isShown ? 0 : 1)
                )
                .contentShape(Rectangle())
                // On the label, not the button: on macOS 14 a button keeps the press to itself, and a drag on the
                // button never starts.
                .onDrag {
                    draggedAction = action
                    return NSItemProvider(object: action.keptName as NSString)
                }
        }
        // Deliberately **not** `.disabled` for the un-hideable last chip:
        // SwiftUI dims a disabled button, and a shown-but-dim chip reads as
        // OFF. The model refuses the click anyway; the tooltip says why. Same
        // reason there's no drag-time opacity — a drag released outside the
        // strip never calls `performDrop`, so the dim would stick until the
        // next drag. Live reordering is the drag feedback.
        // Just the name — the same words the row button's own tooltip shows.
        // What a click does lives in the section's caption instead of being
        // repeated on every chip.
        .buttonStyle(.plain)
        .help(name(of: action))
        .accessibilityRepresentation {
            Toggle(name(of: action), isOn: Binding { isShown } set: { _ in selection.toggle(action) })
                .toggleStyle(.checkbox)
                .spokenMoves(earlier: move(action, by: -1), later: move(action, by: 1))
        }
        .onDrop(of: [UTType.plainText],
                delegate: RowActionDropDelegate(target: action,
                                                isShownZone: isShown,
                                                selection: selection,
                                                draggedAction: $draggedAction))
    }

    /// The drag's reorder without a pointer: onto the chip `offset` places away, or `nil` where there is none.
    private func move(_ action: RowAction, by offset: Int) -> (() -> Void)? {
        selection.neighbor(of: action, by: offset).map { target in { selection.place(action, onto: target) } }
    }

    private func name(of action: RowAction) -> String {
        action.localizedName(copiesComposedName: copiesComposedName)
    }
}

/// Live-reorder routing for ``RowActionsEditor``: all the moving happens in
/// `dropEntered`, so releasing the drag just clears state. Where the action
/// goes is the selection's to decide (``RowActionSelection/place(_:onto:)``,
/// ``RowActionSelection/hide(_:)``); this only says which zone and chip the
/// pointer is over, and animates the change.
private struct RowActionDropDelegate: DropDelegate {
    let target: RowAction
    let isShownZone: Bool
    let selection: RowActionSelection
    @Binding var draggedAction: RowAction?

    func validateDrop(info: DropInfo) -> Bool { draggedAction != nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropEntered(info: DropInfo) {
        guard let dragged = draggedAction else { return }
        withAnimation {
            if isShownZone {
                // Onto a shown chip: a reorder, or a hidden action crossing in
                // straight to that position.
                selection.place(dragged, onto: target)
            } else {
                // Onto a hidden chip: hidden (unless it's the last one shown).
                selection.hide(dragged)
            }
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedAction = nil
        return true
    }
}
