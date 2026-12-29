import SwiftUI
import AppKit
import Presentation

/// A collapsible strip of quick option controls, docked at the bottom of a
/// window — faster to reach than a Settings window. **Data-driven**: the rows
/// are whatever the passed ``QuickOptionsSelection`` says, in its order, each
/// rendered by ``QuickOptionControl``. The user curates that list with the
/// checkboxes in Settings ▸ Features (per window tab); this view just
/// reflects it.
///
/// Used by *both* feature windows — the Manual Convert window passes its
/// selection (``QuickOptionsSelection/manualBar(lists:)``) and the Watched
/// Folders window its own (``QuickOptionsSelection/watchedBar(lists:)``).
struct QuickOptionsBar: View {
    @Bindable var viewModel: ContentViewModel
    var selection: QuickOptionsSelection
    /// This window's row-action list, for the ``RowActionsEditor`` row.
    var rowActions: RowActionSelection

    /// Height of the whole content region (from the host window's
    /// `GeometryReader`). The expandable list is capped against this so it never
    /// pushes its own bottom — scrollbar and last row — past the window edge.
    var availableHeight: CGFloat

    /// Which Features sub-tab this window's options live under. The gear
    /// button deep-links there — Settings ▸ Features ▸ *this window's tab* — so
    /// "configure this bar" is one click, not a navigate-to-find.
    var settingsDestination: FeaturesSubTab

    /// A feature from outside the repository, which may have a button beside the gear — nil in this repository's own
    /// build.
    let extraFeature: (any ExtraFeature)?

    /// Whether the panel is expanded. Session-only UI chrome state — every launch
    /// starts expanded; collapsing it only lasts until the app quits.
    @State private var isExpanded = true

    /// Opens the Settings scene — the same one the status item's **Preferences…**
    /// entry opens. `NSApp.activate` is still required (we're a permanent
    /// accessory app) so the freshly opened window can become key.
    @Environment(\.openSettings) private var openSettings

    /// Settings' selected tab and Features sub-tab — the screens' own state,
    /// written here before opening Settings so it lands on this window's tab.
    @AppStorage(PreferenceView.tabSelectionKey)
    private var settingsTab = PreferenceTab.general.keptName
    @AppStorage(FeaturesSubTab.selectionKey)
    private var featuresSubTab = FeaturesSubTab.manualConvert.keptName

    /// Measured natural height of the expanded option list. Drives the capped,
    /// scrollable container below.
    @State private var optionsContentHeight: CGFloat = 0

    /// Space kept for everything *above* the expandable list — the window's
    /// content, the dividers, and this panel's own header. The list is capped
    /// at `availableHeight − this`, so the content area never drops below this
    /// and the list's own bottom stays inside the window.
    ///
    /// Sized to the **drop zone's minimum** (~290) plus this panel's header,
    /// because the drop zone refuses to shrink below that — reserve any less and
    /// the two together overrun the window and the list's bottom clips. (The
    /// watched window is roomier than that minimum, so the same reserve is
    /// safely conservative there.)
    private static let reservedForContent: CGFloat = 340

    /// Smallest the expandable list is allowed to shrink to before it just
    /// scrolls — so even in the shortest window a sliver of the list shows
    /// (kept low enough that drop-zone-min + this still fits the 380 floor).
    private static let optionsMinHeight: CGFloat = 44

    /// The list's height ceiling for the current window: whatever's left after
    /// reserving room for the content area, but never below ``optionsMinHeight``.
    private var optionsMaxHeight: CGFloat {
        max(Self.optionsMinHeight, availableHeight - Self.reservedForContent)
    }

    /// With no curated options the bar collapses to just the trailing buttons —
    /// no expand/collapse label, no chevron, no expandable region (and none
    /// of its animation). The gear stays so the user can always open Settings
    /// to add options back.
    private var hasItems: Bool { !selection.items.isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            header

            if hasItems, isExpanded {
                Divider()
                optionsScroll
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: hasItems)
    }

    /// The expanded options, capped in height and internally scrollable. The
    /// container tracks the *measured* content height up to ``optionsMaxHeight``,
    /// so a short list fits exactly while a long one scrolls — the panel never
    /// pushes content off the window.
    private var optionsScroll: some View {
        ScrollView {
            optionControls
                .padding(.horizontal, 20)
                .padding(.top, 10)
                // Extra breathing room below the last row so it doesn't crowd
                // the window's rounded bottom edge.
                .padding(.bottom, 18)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: OptionsHeightKey.self,
                            value: proxy.size.height
                        )
                    }
                )
        }
        .frame(height: min(optionsContentHeight, optionsMaxHeight))
        .scrollBounceBehavior(.basedOnSize)
        .onPreferenceChange(OptionsHeightKey.self) { optionsContentHeight = $0 }
    }

    /// Always-visible row that toggles the panel open/closed, with a gear button
    /// on the trailing edge that jumps to the full Settings window — and before
    /// it the button of a feature from outside the repository, when it has one.
    private var header: some View {
        HStack(spacing: 6) {
            if hasItems {
                // Expand/collapse target — fills all the space the trailing
                // buttons don't, so users can click anywhere on the wide strip
                // to toggle.
                Button {
                    isExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        Text("Quick Options")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .spoken(asDisclosureOf: "Quick Options", isExpanded: isExpanded)
            } else {
                // Nothing to expand — only the trailing buttons remain, held at
                // their edge.
                Spacer(minLength: 0)
            }

            if let extra = extraFeature?.optionsBarButton() {
                trailingButton(extra.symbol, name: Text(verbatim: extra.name)) {
                    openSettings(on: extra.pane)
                }
                // A little apart from the gear, so neither is pressed for the other.
                .padding(.trailing, 4)
            }

            // The Settings shortcut. Lands on this window's own Features tab.
            trailingButton("gearshape", name: Text("Open Settings")) {
                featuresSubTab = settingsDestination.keptName
                openSettings(on: PreferenceTab.features.keptName)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    /// Plain-styled so it sits flush with the header chrome — no button-shaped
    /// framing inside an otherwise borderless strip.
    private func trailingButton(_ symbol: String, name: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.callout)
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
    }

    /// Opens Settings on the tab kept under `tab`. Writing the selection key
    /// *before* `openSettings()` is the same pattern `AboutMenuItem` uses —
    /// works whether the Settings window is closed (fresh content reads the
    /// key) or already open (`@AppStorage` observers re-render live).
    private func openSettings(on tab: String) {
        settingsTab = tab
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    /// The options, built from the user's curated selection. Every option is a
    /// one-line row showing just its control; the section caption stays
    /// hidden until the pointer is over the row, then fades in beside
    /// the control — unless **Always show sections** pins it visible
    /// (see ``CompactOptionRow``).
    private var optionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(selection.items) { item in
                CompactOptionRow(item: item,
                                 viewModel: viewModel,
                                 rowActions: rowActions)
            }
        }
        .toggleStyle(.checkbox)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A single row in the bar's compact layout: just the control, with its
/// section caption tucked beside it and revealed only on hover
/// (fading in/out) — so the row stays clean but the option's origin is one
/// hover away. The **Always show sections** toggle (in the customizer sheet)
/// pins it visible instead.
private struct CompactOptionRow: View {
    let item: QuickOptionItem
    let viewModel: ContentViewModel
    let rowActions: RowActionSelection

    @AppStorage(QuickOptionsBarDisplay.alwaysShowsSectionKey)
    private var alwaysShowsSection = QuickOptionsBarDisplay.alwaysShowsSectionDefault
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            QuickOptionControl(item: item,
                               viewModel: viewModel,
                               rowActions: rowActions)
            // Right beside the control (not far-right) so the eye catches it.
            QuickOptionSectionLabel(item: item)
                .opacity(alwaysShowsSection || isHovering ? 1 : 0)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.18)) {
                isHovering = hovering
            }
        }
    }
}

/// Carries the expanded option list's measured natural height up to the bar so
/// it can cap + scroll the area (see ``QuickOptionsBar/optionsScroll``).
private struct OptionsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
