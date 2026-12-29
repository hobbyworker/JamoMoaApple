import SwiftUI
import AppKit
import KeyboardShortcuts
import UniformTypeIdentifiers
import Presentation

/// Settings window shown via the menu bar's **Preferences…** item. 1Password-style
/// sidebar on the left lists categories; the selected ``PreferenceTab`` decides
/// which pane fills the detail area on the right.
///
/// Quick-option panes are bound to the same ``ContentViewModel`` state as
/// ``QuickOptionsBar``, so flipping a switch in either place is immediately
/// visible in the other. New categories: add a case to ``PreferenceTab``,
/// give it a sidebar icon, and add a matching pane in ``detail``.
struct PreferenceView: View {
    @Bindable var viewModel: ContentViewModel
    /// The main (Manual Convert) window's bar selection.
    @Bindable var quickOptions: QuickOptionsSelection
    /// The Watched Folders window's bar selection.
    @Bindable var watchedQuickOptions: QuickOptionsSelection
    /// Each window's row-action list (which buttons its rows show, in order).
    @Bindable var rowActions: RowActionSelection
    @Bindable var watchedRowActions: RowActionSelection
    /// What reaches outside the screen: opening at login, the Dock icon, the
    /// language, export · import · reset.
    var appSettings: AppSettingsViewModel
    /// The notification switches and the system's permission.
    var notifications: ResultNotifications
    /// The global shortcuts the General pane records.
    let summonShortcuts: SummonShortcutsViewModel
    /// Panes that live outside this repository, listed after the built-in ones.
    let extraPanes: ExtraPanes
    /// What the build adds to General and About from outside the repository — nil in this repository's own build.
    let extraFeature: (any ExtraFeature)?
    /// The developer log — its switch is developer mode.
    let developerLog: DeveloperLog
    /// The app's facts — its name, version and site.
    let appInfo: AppInfo

    /// The feature windows' level flags — read here so the Settings window can
    /// keep itself clickable-to-front when *either* feature window floats (see
    /// ``WindowConfigurator``).
    @AppStorage(ManualConvertWindowOption.alwaysOnTopKey)
    private var mainAlwaysOnTop = false
    @AppStorage(WatchedFoldersWindowOption.alwaysOnTopKey)
    private var watchedAlwaysOnTop = false

    /// `UserDefaults`-backed so the *app menu's* `JamoMoa에 관하여` override
    /// (see ``AboutMenuItem``) can pre-select the About tab
    /// by writing this key before calling `openSettings()`. Persisted across
    /// launches as a side benefit — matches macOS's standard "remember the
    /// last-selected pane" Settings behavior.
    static let tabSelectionKey = "preferenceTab"

    @AppStorage(Self.tabSelectionKey)
    private var selectionRaw: String = PreferenceTab.general.keptName

    /// The sheet that is up; `nil` = none. The panes ask for theirs, the window shows it — see ``PreferenceSheet``.
    @State private var sheet: PreferenceSheet?

    /// The stored tab's kept name. One that no longer exists — a removed tab,
    /// or an extra pane this build doesn't have — falls back to General.
    private var selection: Binding<String> {
        Binding(
            get: {
                let raw = selectionRaw
                if PreferenceTab(keptName: raw) != nil || extraPanes.panes.contains(where: { $0.id == raw }) {
                    return raw
                }
                return PreferenceTab.general.keptName
            },
            set: { selectionRaw = $0 }
        )
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            detail
        }
        .frame(width: 720, height: 520)
        // An export, an import or a relaunch that didn't go through — from any pane: the language's relaunch is
        // asked in UI, the others in General. What to tell is the view model's; this only shows it.
        .alert(Text(verbatim: appSettings.problem?.title ?? ""),
               isPresented: Binding(get: { appSettings.problem != nil },
                                    set: { if !$0 { appSettings.dismissProblem() } }),
               presenting: appSettings.problem) { _ in
        } message: { problem in
            Text(verbatim: problem.message)
        }
        .sheet(item: $sheet) { content(of: $0) }
        // Mirror the feature windows' level: either one floating would
        // otherwise sit permanently above a `.normal` Settings window
        // (levels are absolute — see ``WindowConfigurator``). The `Settings`
        // scene doesn't have the accessory-app Windows-menu quirk, so it
        // opts out of that half. On macOS 14 it also names the window in the
        // app's language — that system has no translation for the title.
        .background(WindowConfigurator(
            keepsOnTop: mainAlwaysOnTop || watchedAlwaysOnTop,
            clearsWindowsMenuExclusion: false,
            macOS14Title: String(localized: "\(appInfo.displayName) Settings")
        ))
    }

    /// Always-visible category list. Uses `.listStyle(.sidebar)` to get the
    /// translucent material background that matches the macOS Settings look.
    private var sidebar: some View {
        List(selection: selection) {
            ForEach(PreferenceTab.primary) { tab in
                PreferenceSidebarLabel(tab: tab)
                    .tag(tab.keptName)
            }
            // Visual break between the everyday panes and the utility/meta
            // panes (Developer, About). A `Divider()` row carries no `.tag`,
            // so it stays non-selectable.
            Divider()
            ForEach(PreferenceTab.secondary) { tab in
                PreferenceSidebarLabel(tab: tab)
                    .tag(tab.keptName)
            }
            ForEach(extraPanes.panes) { pane in
                PreferenceSidebarLabel(pane: pane)
                    .tag(pane.id)
            }
        }
        .listStyle(.sidebar)
        .frame(width: 200)
    }

    @ViewBuilder
    private func content(of sheet: PreferenceSheet) -> some View {
        switch sheet {
        case .resetConfirmation:
            ResetConfirmationSheet(appInfo: appInfo) {
                appSettings.resetHold {
                    // Close first; the reset follows. The sheet coming away is
                    // the only immediate acknowledgement the hold gets — the
                    // relaunch that follows takes a beat — and it also means no
                    // sheet is still up when the relaunch terminates this
                    // instance.
                    self.sheet = nil
                }
            }
        case .quickOptions(.manualConvert):
            QuickOptionsCustomizer(selection: quickOptions)
        case .quickOptions(.watchedFolders):
            QuickOptionsCustomizer(selection: watchedQuickOptions)
        case .licenses:
            LicensesSheet(appInfo: appInfo)
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let tab = PreferenceTab(keptName: selection.wrappedValue) {
            builtInPane(tab)
        } else if let pane = extraPanes.panes.first(where: { $0.id == selection.wrappedValue }) {
            pane.content()
        } else {
            builtInPane(.general)
        }
    }

    @ViewBuilder
    private func builtInPane(_ tab: PreferenceTab) -> some View {
        switch tab {
        case .general:
            GeneralPreferencePane(appSettings: appSettings, summonShortcuts: summonShortcuts, appInfo: appInfo,
                                  extraRows: extraFeature?.generalRows(), sheet: $sheet)
        case .features:
            FeaturesPreferencePane(viewModel: viewModel,
                                   rowActions: rowActions,
                                   watchedRowActions: watchedRowActions,
                                   sheet: $sheet)
        case .notifications:
            NotificationsPreferencePane(notifications: notifications, appInfo: appInfo)
        case .ui:
            UIPreferencePane(appSettings: appSettings, appInfo: appInfo)
        case .developer:
            DeveloperPreferencePane(log: developerLog)
        case .about:
            AboutPreferencePane(appInfo: appInfo, extraButtons: extraFeature?.aboutButtons(), sheet: $sheet)
        }
    }
}

/// The sheets the Settings window shows. They hang on the window's root, never on a pane: on macOS 14 a sheet on a
/// pane that wasn't the first one drawn doesn't open — switching tabs, then pressing the button, did nothing.
private nonisolated enum PreferenceSheet: Hashable, Identifiable {
    /// The whole-settings reset, held to confirm.
    case resetConfirmation
    /// The quick options bar of one feature window.
    case quickOptions(FeaturesSubTab)
    case licenses

    var id: Self { self }
}

/// A single row in the Preferences sidebar. Order in ``allCases`` is the order
/// shown to the user.
nonisolated enum PreferenceTab: KeptChoice, Identifiable {
    case general
    case features
    case notifications
    case ui
    /// Developer mode, and with it what a user hands over with a report: the diagnostics and the log.
    case developer
    case about

    var id: Self { self }

    var keptName: String {
        switch self {
        case .general: "general"
        case .features: "features"
        case .notifications: "notifications"
        case .ui: "ui"
        case .developer: "developer"
        case .about: "about"
        }
    }

    /// Everyday settings, shown as the top group in the sidebar. The bar
    /// configurators live at the bottom of each Features tab, next to the very
    /// options they surface; a stored `preferenceTab` of a tab that no longer
    /// exists (such as `"quickOptions"`) falls back to `.general`.
    static let primary: [PreferenceTab] = [.general, .features, .notifications, .ui]
    /// Utility / meta panes, shown below a divider at the bottom. Panes from
    /// outside the repository (``ExtraPanes``) follow them.
    static let secondary: [PreferenceTab] = [.developer, .about]

    var title: Text {
        switch self {
        case .general:      Text("General")
        case .features:     Text("Features")
        case .notifications: Text("Notifications")
        case .ui:           Text("UI")
        case .developer:    Text("Developer")
        case .about:        Text("About")
        }
    }

    /// SF Symbol drawn in white inside the colored chip.
    fileprivate var systemImage: String {
        switch self {
        case .general:      "gearshape.fill"
        case .features:     "slider.horizontal.3"
        case .notifications: "bell.badge.fill"
        case .ui:           "paintbrush.fill"
        case .developer:    "hammer.fill"
        case .about:        "info"
        }
    }

    /// Background tint of the chip — one color per category.
    fileprivate var iconColor: Color {
        switch self {
        case .general:      .blue
        case .features:     .green
        case .notifications: .red
        case .ui:           .pink
        case .developer:    .indigo
        case .about:        .gray
        }
    }
}

/// A sidebar row: colored rounded chip + localized title.
private struct PreferenceSidebarLabel: View {
    private let title: Text
    private let systemImage: String
    private let color: Color

    init(tab: PreferenceTab) {
        title = tab.title
        systemImage = tab.systemImage
        color = tab.iconColor
    }

    /// A pane from outside the repository — its title is already localized.
    init(pane: ExtraPane) {
        title = Text(verbatim: pane.title)
        systemImage = pane.systemImage
        color = pane.color
    }

    var body: some View {
        Label {
            title
        } icon: {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(color.gradient)
                )
        }
    }
}

// MARK: - Panes

/// The General pane. Two labeled sections:
///   - **App** — app-level behavior: launch at login, and rows the build
///     may add from outside the repository.
///   - **Shortcuts** — the global summon shortcuts.
///
/// Only *app-level* behavior lives here. The per-window and workflow options
/// (always-on-top per window, drop scanning, copy shaping) all belong to
/// ``FeaturesPreferencePane`` — "always on top" is per-window (each feature
/// window pins independently), so the toggle lives with its window's tab.
/// **로그인 시 자동 실행** goes through ``AppSettingsViewModel`` to the system
/// service, which stays the source of truth.
private struct GeneralPreferencePane: View {
    var appSettings: AppSettingsViewModel
    let summonShortcuts: SummonShortcutsViewModel
    let appInfo: AppInfo
    /// The build's rows for the **App** section (``ExtraFeature/generalRows()``).
    let extraRows: AnyView?
    @Binding var sheet: PreferenceSheet?

    var body: some View {
        VStack(spacing: 0) {
            settingsForm
            Divider()
            // Open footer (not a grouped-form card) for the whole-settings
            // actions — these are one-shot operations, not preferences, so they
            // read better as plain buttons than as switch rows.
            SettingsManagementSection(appSettings: appSettings, appInfo: appInfo, sheet: $sheet)
        }
    }

    private var settingsForm: some View {
        Form {
            Section {
                LaunchAtLoginToggle(appSettings: appSettings)
                if let extraRows {
                    extraRows
                }
            } header: {
                Text("App")
            }

            // The global shortcuts — recorded here, kept and registered by
            // ``SummonShortcutsViewModel``. Shipped with no default combinations
            // on purpose — silently registering a system-level chord at first
            // launch is the fastest way to step on someone else's habits. Each
            // feature only switches on once the user records something here.
            // One recorder per feature window — the windows are peers, so their
            // shortcuts are too (a single "Show JamoMoa" wouldn't say *which*
            // window).
            Section {
                KeyboardShortcuts.Recorder("Show Manual Convert", shortcut: shortcut(for: .manualConvert))
                KeyboardShortcuts.Recorder("Show Watched Folders", shortcut: shortcut(for: .watchedFolders))
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("These shortcuts bring the \(appInfo.displayName) windows forward from anywhere.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// The recorder's value: what the shortcut is set to, read when the recorder asks; what the user records is kept
    /// and works at once.
    private func shortcut(for window: FeatureWindow) -> Binding<KeyboardShortcuts.Shortcut?> {
        Binding(
            get: {
                summonShortcuts.chord(for: window)
                    .map { KeyboardShortcuts.Shortcut(carbonKeyCode: $0.keyCode, carbonModifiers: $0.modifiers) }
            },
            set: { shortcut in
                summonShortcuts.setChord(
                    shortcut.map { ShortcutChord(keyCode: $0.carbonKeyCode, modifiers: $0.carbonModifiers) },
                    for: window)
            })
    }
}

/// The whole-settings actions under General: export, import, reset. The
/// screen shows the panels and the confirmation; what is portable, what a
/// file may bring in and what a reset clears are the Domain's rules
/// (`SettingsTransfer`), run by ``AppSettingsViewModel``. Import and Reset
/// relaunch afterward, because live values are cached for the process
/// lifetime and wouldn't otherwise reflect the change. Login-item state lives
/// in a system service, not in the settings, so it's intentionally untouched.
private struct SettingsManagementSection: View {
    var appSettings: AppSettingsViewModel
    let appInfo: AppInfo
    @Binding var sheet: PreferenceSheet?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Button("Export Settings…") { exportSettings() }
                Button("Import Settings…") { importSettings() }
                Spacer()
                // A sheet rather than `.alert` — see ``ResetConfirmationSheet`` for
                // why the system alert can't host the button this needs.
                Button("Reset All Settings…") { sheet = .resetConfirmation }
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The kind of file a settings file is, for the panels — named by its extension, which the settings' form gives.
    private var settingsFileTypes: [UTType] {
        UTType(filenameExtension: appSettings.settingsFileExtension).map { [$0] } ?? []
    }

    /// Offers a save panel for the portable settings — none when there is nothing to export, which the view model
    /// tells the user.
    private func exportSettings() {
        guard appSettings.beginExport() else { return }

        let panel = NSSavePanel()
        panel.allowedContentTypes = settingsFileTypes
        panel.nameFieldStringValue = appSettings.suggestedExportName(fileStem: appInfo.fileStem)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appSettings.exportSettings(to: url)
    }

    /// Offers an open panel; a settings file replaces the portable settings and
    /// the app relaunches.
    private func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = settingsFileTypes
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        appSettings.importSettings(from: url)
    }
}

/// The reset confirmation. A **sheet rather than `.alert`**, and that is the
/// whole reason it exists as its own view.
///
/// **Hold to confirm**: pressing Reset starts a countdown in the button's own
/// label — 5, 4, 3, 2, 1 — and only a press that survives to zero resets
/// anything. Let go early and the word comes back; the next press starts
/// over at 5. A slip of the mouse can't reach an irreversible action, and
/// the delay is spent watching the thing you are about to do rather than
/// reading about it. How long, and that only zero resets, is ``ResetHold``'s;
/// this view tells it when the press starts and ends, and draws its count.
///
/// `.alert` cannot host that button. Its actions are `Button`s in name only —
/// macOS draws them as NSAlert buttons, which report a completed click and
/// nothing else, so there is no press-down to start on and no release to
/// cancel on. (Nor do alert contents reliably re-render while presented, so
/// even the digits would be a gamble.) A sheet gives a real SwiftUI button.
private struct ResetConfirmationSheet: View {
    let appInfo: AppInfo

    @Environment(\.dismiss) private var dismiss
    /// Made once, when the sheet first comes up.
    @State private var hold: ResetHold
    /// Whether the button is being held down.
    @State private var isHolding = false

    init(appInfo: AppInfo, hold: () -> ResetHold) {
        self.appInfo = appInfo
        _hold = State(initialValue: hold())
    }

    /// The button's width, taken from its widest state so a one-digit
    /// countdown doesn't shrink it mid-press. Measured for the same reason
    /// ``RowAction/columnWidth`` is — `초기화` / `Reset` / `リセット` /
    /// `Đặt lại` are four different widths.
    private static let labelWidth: CGFloat = {
        let button = NSButton(title: String(localized: "Reset"), target: nil, action: nil)
        button.bezelStyle = .rounded
        return max(button.fittingSize.width - 24, 40).rounded(.up)
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reset all settings?")
                .font(.headline)
            Text("Every preference returns to its default and \(appInfo.displayName) relaunches. This can't be undone.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Hold Reset until the countdown ends.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                resetButton
            }
            .padding(.top, 6)
        }
        .padding(20)
        .frame(width: 380)
        // The hold runs while the press lasts. Ending the press cancels it —
        // and so does the sheet going away mid-press, which is the safe way
        // for that to read.
        .task(id: isHolding) {
            if isHolding {
                await hold.hold()
            } else {
                hold.release()
            }
        }
    }

    private var resetButton: some View {
        Button {
            // The pointer never gets here — ``pressArea`` lies over the button. What does is a press that can't last:
            // VoiceOver's, or a key's. It starts the count and the next one stops it, so the seconds to change one's
            // mind in are the same.
            isHolding.toggle()
        } label: {
            Group {
                if let remaining = hold.remaining {
                    Text(remaining, format: .number).monospacedDigit()
                } else {
                    Text("Reset")
                }
            }
            .frame(width: Self.labelWidth)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        // The button's own pressed look, drawn here because the press never reaches it — see ``pressArea``.
        .colorMultiply(Color(white: isHolding ? 0.93 : 1))
        .overlay { pressArea }
        .accessibilityLabel(Text("Reset"))
        .accessibilityValue(hold.remaining.map { Text($0, format: .number) } ?? Text(verbatim: ""))
        .accessibilityHint(Text("Press to start the countdown. Press again to stop it."))
    }

    /// Takes the press in the button's place, lying over it. On macOS 14 the button is an AppKit control whose own
    /// tracking keeps every mouse event until the release: gestures on the button itself never saw the press, and
    /// holding it did nothing.
    private var pressArea: some View {
        GeometryReader { proxy in
            Color.clear
                .contentShape(Rectangle())
                // The press **starts** here, not in the drag gesture. On macOS a
                // `DragGesture(minimumDistance: 0)` doesn't promise an `onChanged`
                // before a real drag event arrives, and a press that doesn't
                // move has to count too — a button only unsteady hands can use
                // is not a button.
                // `minimumDuration: .infinity` means `perform` never runs; the press
                // callback is the whole point.
                .onLongPressGesture(minimumDuration: .infinity, maximumDistance: .infinity) {
                    // Long-pressing by itself does nothing. The count has to reach 0.
                } onPressingChanged: { pressing in
                    isHolding = pressing
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 0)
                        // Dragging off the button cancels, the way an ordinary button
                        // releases its press. `onPressingChanged` does **not** report
                        // that (measured: two seconds on the button, dragged away,
                        // released five seconds later — it reset anyway). For
                        // something irreversible that is wrong in the dangerous
                        // direction: dragging away is exactly how people back out of
                        // a click they regret. Coming back in doesn't resume — press
                        // again to start again.
                        .onChanged { value in
                            guard isHolding,
                                  !CGRect(origin: .zero, size: proxy.size).contains(value.location)
                            else { return }
                            isHolding = false
                        }
                        // Release is taken here too — this one does arrive when the
                        // mouse comes up outside the button.
                        .onEnded { _ in isHolding = false }
                )
        }
        .accessibilityHidden(true)
    }
}

/// Which of the two feature surfaces the Features pane is showing.
///
/// Internal (not pane-private) because each window's ``QuickOptionsBar`` gear
/// deep-links into its own tab: it writes ``selectionKey`` (and
/// `PreferenceView.tabSelectionKey`) before calling `openSettings()` — the
/// same key-before-open pattern `AboutMenuItem` uses for the About tab.
nonisolated enum FeaturesSubTab: KeptChoice {
    case manualConvert
    case watchedFolders

    var keptName: String {
        switch self {
        case .manualConvert: "manualConvert"
        case .watchedFolders: "watchedFolders"
        }
    }

    /// The same two names the menu bar and window titles use.
    var title: LocalizedStringKey {
        switch self {
        case .manualConvert:  "Manual Convert"
        case .watchedFolders: "Watched Folders"
        }
    }

    /// `UserDefaults` key backing the segmented control's selection —
    /// persisted so Settings reopens on the sub-surface last worked in.
    static let selectionKey = "preferenceFeaturesTab"
}

/// The Features pane — options that shape the two feature *windows* (as
/// opposed to the app's own behavior, which lives in
/// ``GeneralPreferencePane``). Split by a top segmented control into the two
/// peer surfaces, mirroring the menu bar. Each tab leads with its window's
/// own **Always on top** (the per-window chrome flag is the headline of
/// "this window's settings"), then the workflow options, and ends with a
/// **Customize Quick Options…** button.
///
/// That button replaced the earlier per-tab checkbox rows: those looked
/// identical to the feature toggles right above them, which read as more
/// features rather than bar curation. The customizer opens as a sheet
/// (``QuickOptionsCustomizer``) with shown/hidden zones, drag between them,
/// and drag-to-reorder — the "Customize Toolbar…" shape.
private struct FeaturesPreferencePane: View {
    @Bindable var viewModel: ContentViewModel
    /// Each window's row-action list — the same instances its table and its
    /// quick-options bar use, so editing here is live in the window.
    var rowActions: RowActionSelection
    var watchedRowActions: RowActionSelection
    @Binding var sheet: PreferenceSheet?

    /// Persisted like the sidebar tab (`PreferenceView.tabSelectionKey`) so
    /// reopening Settings lands on the sub-surface last worked in — and so
    /// the bars' gear buttons can pre-select a tab by writing the same key.
    @AppStorage(FeaturesSubTab.selectionKey)
    private var subTabRaw = FeaturesSubTab.manualConvert.keptName

    @AppStorage(ManualConvertWindowOption.alwaysOnTopKey)
    private var mainAlwaysOnTop = false

    @AppStorage(WatchedFoldersWindowOption.alwaysOnTopKey)
    private var watchedAlwaysOnTop = false

    private var subTab: Binding<FeaturesSubTab> {
        Binding(
            get: { FeaturesSubTab(keptName: subTabRaw) ?? .manualConvert },
            set: { subTabRaw = $0.keptName }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // The same two names the menu bar uses — the segmented control is
            // the pane-level echo of that peer-feature split.
            Picker("", selection: subTab) {
                Text(FeaturesSubTab.manualConvert.title).tag(FeaturesSubTab.manualConvert)
                Text(FeaturesSubTab.watchedFolders.title).tag(FeaturesSubTab.watchedFolders)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.top, 16)

            switch subTab.wrappedValue {
            case .manualConvert:
                manualForm
            case .watchedFolders:
                watchedForm
            }
        }
    }

    private var manualForm: some View {
        Form {
            Section {
                Toggle("Always on top",
                       isOn: $mainAlwaysOnTop)
            } header: {
                Text("Window")
            }

            Section {
                Toggle("Add folder contents too",
                       isOn: $viewModel.addsFolderContentsRecursively)
            } header: {
                Text("Import")
            }

            Section {
                Toggle("Compose name",
                       isOn: $viewModel.copiesComposedName)
                Toggle("Include extension",
                       isOn: $viewModel.copiesExtension)
            } header: {
                Text("Copying file name")
            }

            rowActionsSection(for: rowActions)
            quickOptionsSection(opening: .manualConvert)
        }
        .formStyle(.grouped)
    }

    private var watchedForm: some View {
        Form {
            Section {
                Toggle("Always on top", isOn: $watchedAlwaysOnTop)
            } header: {
                Text("Window")
            }

            rowActionsSection(for: watchedRowActions)
            quickOptionsSection(opening: .watchedFolders)
        }
        .formStyle(.grouped)
    }

    /// The row-buttons editor for this tab's window — the same
    /// ``RowActionsEditor`` its quick-options bar can show, minus the leading
    /// label (the section header already names it), with the explanation
    /// riding under it as a caption.
    private func rowActionsSection(for selection: RowActionSelection) -> some View {
        Section {
            RowActionsEditor(selection: selection,
                             copiesComposedName: viewModel.copiesComposedName)
        } header: {
            Text("Quick Actions")
        } footer: {
            // A **Section footer**, not a caption row inside the card: it
            // renders below the group box at full width, which is macOS's own
            // shape for "this is what the group does" — and it takes the form
            // style's own footer styling, so no `.font`/`.foregroundStyle`
            // here (measured: the default is one notch larger than
            // `.caption`, both one line).
            //
            // The interaction is explained once, here — the chips themselves
            // only name their button.
            Text("Click a button to show or hide it; drag to reorder. At least one stays visible.")
        }
    }

    /// The bar-curation entry: a button opening ``QuickOptionsCustomizer``
    /// for this tab's window, with the explanation in the section footer —
    /// the same shape as ``rowActionsSection(for:)`` right above it.
    private func quickOptionsSection(opening target: FeaturesSubTab) -> some View {
        Section {
            Button("Customize Quick Options…") {
                sheet = .quickOptions(target)
            }
        } header: {
            Text("Quick Options")
        } footer: {
            Text("Choose and order the options shown in the quick options bar at the bottom of the window.")
        }
    }
}

/// The Notifications pane. One toggle + an OS-permission status section.
///
/// Two *independent* switches decide whether a banner actually appears:
///   1. the app-level toggle here (``ResultNotifications`` checks it before
///      posting — off means the app never even hands the notification to the
///      system, regardless of OS permission);
///   2. macOS's own per-app notification permission (the system can block
///      what the app sends).
/// Because the user can't see №2 from inside the app, the pane *shows* it:
/// when permission is denied a warning row explains that no banner will
/// appear no matter what the toggle says, with a deep link into System
/// Settings ▸ Notifications (macOS has no iOS-style per-app settings page;
/// the `x-apple.systempreferences:` scheme with the app's bundle id is the
/// closest thing). An undecided permission gets a "request now" button
/// instead — pressing it inside the app is the best possible prompt context.
/// The status is read again every couple of seconds while the pane shows, so
/// flipping the switch in System Settings updates the row live.
private struct NotificationsPreferencePane: View {
    @Bindable var notifications: ResultNotifications
    /// For the deep link to this app's entry in System Settings.
    let appInfo: AppInfo

    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            // Master switch: the app's own notification feature as a whole
            // (independent of the OS permission — off means the app never
            // hands anything to the system). Headerless, same shape as the
            // Developer pane's mode toggle. The OS-permission warning lives
            // as a row right below the switch — same section, since both
            // answer the one question "will a banner actually appear?".
            Section {
                Toggle("Enable notifications", isOn: $notifications.isEnabled)

                // What to warn about, and so what to offer, is the view model's — this draws it.
                switch notifications.permissionWarning {
                case .turnedOff:
                    statusRow(
                        symbol: "exclamationmark.triangle.fill",
                        color: .yellow,
                        title: Text("Notifications are turned off in macOS System Settings."),
                        detail: Text("Banners won't appear regardless of the settings below.")
                    ) {
                        Button("Open System Settings") {
                            openSystemNotificationSettings()
                        }
                    }
                case .undecided:
                    statusRow(
                        symbol: "questionmark.circle.fill",
                        color: .secondary,
                        title: Text("Notification permission hasn't been decided yet."),
                        detail: nil
                    ) {
                        Button("Request Permission…") {
                            Task { await notifications.requestPermission() }
                        }
                    }
                case nil:
                    // Allowed (or not read yet): nothing to warn about.
                    EmptyView()
                }
            }

            // Per-kind detail switches — *hidden* (not just disabled) while
            // the master is off, mirroring the Developer pane's reveal.
            // One section per feature surface (the same peer split the menu
            // bar and the Features pane use); a new notification kind gets a
            // row in whichever feature it belongs to. The kinds were already
            // independently keyed and gated; this split is the grouping
            // catching up.
            if notifications.isEnabled {
                Section {
                    // Descriptions ride inside the rows, right under their
                    // toggles (a Section footer renders outside the card,
                    // detached from the row it explains).
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Show conversion result notifications",
                               isOn: $notifications.showsServiceResults)
                        Text("Shows a banner when a conversion run from the Finder Services menu finishes.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(FeaturesSubTab.manualConvert.title)
                }

                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Show watched folder notifications",
                               isOn: $notifications.showsWatchedFolderResults)
                        Text("Shows a banner when files added to a watched folder are composed automatically.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(FeaturesSubTab.watchedFolders.title)
                }
            }
        }
        .formStyle(.grouped)
        // Scoped to the master toggle's value — it only changes on a flip,
        // never on pane entry, so this can't replay when switching tabs.
        // (A `withAnimation`-wrapped binding doesn't animate row insertion
        // in macOS's List-backed grouped Form; value-keyed animation does.)
        .animation(.default, value: notifications.isEnabled)
        // A real change of the permission — the user flipped it in System
        // Settings and came back — animates the warning row; the first reading
        // places it silently.
        .animation(.default, value: notifications.permissionChanges)
        // The permission is watched for as long as this pane is visible —
        // how often is ``ResultNotifications``'; `.task` is cancelled when the
        // pane goes away, which ends the watch.
        .task {
            await notifications.watchPermission()
        }
    }

    @ViewBuilder
    private func statusRow(
        symbol: String,
        color: Color,
        title: Text,
        detail: Text?,
        @ViewBuilder action: () -> some View
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                title
                if let detail {
                    detail
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            action()
        }
    }

    /// System Settings ▸ Notifications, ideally landed on this app's entry.
    /// The `id` query parameter is undocumented-but-long-standing; if macOS
    /// ever stops honoring it the pane still opens at the top level.
    private func openSystemNotificationSettings() {
        let base = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        let bundleID = appInfo.bundleIdentifier
        let url = URL(string: "\(base)?id=\(bundleID)") ?? URL(string: base)!
        openURL(url)
    }
}

/// The UI pane — how the app presents itself to the user, independent of what
/// it does to files. Three controls:
///   - ``LanguagePicker`` — the language, through ``AppSettingsViewModel``;
///     relaunch-gated (bundle localizations are cached at process start).
///   - ``AppearancePicker`` — writes `@AppStorage("appearanceMode")`; live
///     (``StatusBarLabel`` applies it at once).
///   - ``DockIconToggle`` — the Dock icon, through ``AppSettingsViewModel``;
///     live, no relaunch.
private struct UIPreferencePane: View {
    var appSettings: AppSettingsViewModel
    let appInfo: AppInfo

    var body: some View {
        Form {
            // One category header for both controls rather than per-control
            // headers: a header that repeated each row's own label (Language /
            // Appearance) would just be visual double-print. The header names
            // the two controls instead of reaching for a word that covers
            // both — "Display" read as *monitor*.
            Section {
                LanguagePicker(appSettings: appSettings, appInfo: appInfo)
                AppearancePicker()
            } header: {
                Text("Language & Appearance")
            } footer: {
                Text("The base language is English. You can follow the system language or choose one yourself.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            // "Dock" stays a proper noun in every locale (it's the macOS Dock).
            Section {
                DockIconToggle(appSettings: appSettings)
            } header: {
                Text("Dock")
            } footer: {
                // What each way means — a note, not a warning: the menu-bar-only way is a fair choice, it just
                // behaves differently.
                Text("When on, the app appears in the Dock and the app switcher like any other app. When off, it appears only in the menu bar, but clicking any icon in the menu bar can send its open windows behind other apps' windows.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// Opening at login, through ``AppSettingsViewModel``. Read afresh whenever the
/// pane appears — the user may have changed it in System Settings since — and,
/// when the system refuses a change (a sandboxed app may need the user's
/// approval), the switch snaps back to what the system says is true.
struct LaunchAtLoginToggle: View {
    var appSettings: AppSettingsViewModel

    var body: some View {
        Toggle("Launch at login", isOn: Binding(
            get: { appSettings.launchesAtLogin },
            set: { appSettings.setLaunchesAtLogin($0) }
        ))
        .onAppear { appSettings.refreshLaunchesAtLogin() }
    }
}

/// Settings ▸ Developer: the **Developer mode** switch, with what the log is and what it's for said under it, and —
/// with it on — the **Log**. The log's **Always on top** binds to the same `@AppStorage` key as the log window's own
/// quick options bar (mirror pattern, same as how General's **Always on top** is duplicated in the main window's
/// ``QuickOptionsBar``), and **Open Log Window** is a discovery shortcut. Turning developer mode off closes the log
/// window and deletes the log.
private struct DeveloperPreferencePane: View {
    @Bindable var log: DeveloperLog

    @AppStorage(DeveloperModeKey.logWindowAlwaysOnTop)
    private var logWindowAlwaysOnTop = false

    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $log.isRecording) {
                    Text("Developer mode")
                }
            } footer: {
                Text("While on, the app keeps a log of what it does, on this Mac only. To report a problem, you can save it from the log window and send it; turning this off deletes the log.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if log.offersWindow {
                Section {
                    Toggle(isOn: $logWindowAlwaysOnTop) {
                        Text("Always on top")
                    }
                        .help(Text("Keeps the log window above other apps' windows so nothing covers it."))
                    Button {
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: WindowID.log)
                    } label: {
                        Text("Open Log Window")
                    }
                } header: {
                    Text("Log")
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// App identity card: icon, localized display name, version + build, the
/// buttons the build may add from outside the repository, a help link, a
/// third-party-licenses viewer, and a copyright line pinned to the bottom.
private struct AboutPreferencePane: View {
    let appInfo: AppInfo
    /// The build's buttons, first of the stack (``ExtraFeature/aboutButtons()``).
    let extraButtons: AnyView?
    @Binding var sheet: PreferenceSheet?

    @Environment(\.openURL) private var openURL

    /// The site's support page in the app's UI language. Nil when the build
    /// names no site — the button is then left out.
    private var supportURL: URL? { appInfo.page("support") }

    /// The privacy policy in the app's UI language. Nil when the build names
    /// no site — the link is then left out.
    private var privacyURL: URL? { appInfo.page("privacy") }

    /// The localized display name (`InfoPlist.strings` when the build has
    /// one), the same name the menus use.
    private var appName: String { appInfo.displayName }

    /// `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` — the two halves of
    /// the version display.
    private var versionLine: String {
        let version = appInfo.version ?? "—"
        let build   = appInfo.build   ?? "—"
        return String(localized: "Version \(version) (build \(build))")
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer()

            // `NSImage.applicationIconName` = "NSApplicationIcon", which AppKit
            // resolves to the app's own icon from the bundle — no asset lookup
            // by name needed.
            if let icon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 96, height: 96)
            }

            Text(appName)
                .font(.system(size: 22, weight: .semibold))

            Text(versionLine)
                .font(.callout)
                .foregroundStyle(.secondary)

            // Buttons stacked at one fixed width — the build's own first, then
            // help, then licenses.
            VStack(spacing: 8) {
                if let extraButtons {
                    extraButtons
                }

                if let supportURL {
                    Button {
                        openURL(supportURL)
                    } label: {
                        Text("Support")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button {
                    sheet = .licenses
                } label: {
                    Text("Open Source Licenses")
                        .frame(maxWidth: .infinity)
                }
            }
            .controlSize(.large)
            .frame(width: 200)
            .padding(.top, 8)

            Spacer()

            // Sits with the copyright rather than in the button stack above:
            // it's a document to reach for once, not an action. Opens in the
            // browser at the same language as the UI.
            if let privacyURL {
                Link(destination: privacyURL) {
                    Text("Privacy Policy")
                }
                .font(.footnote)
            }

            // Copyright is the same in every locale — `verbatim:` keeps SwiftUI
            // out of the LocalizedStringKey overload, no catalog entry needed.
            // The bottom padding stays even without a line.
            Group {
                if !appInfo.copyright.isEmpty {
                    Text(verbatim: appInfo.copyright)
                        .font(.footnote)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Modal sheet that renders the bundled `Licenses-*.md` as proper markdown
/// (typographic hierarchy + monospaced code blocks for the license bodies,
/// not a flat-monospace dump). The files are the single source of truth — add
/// one for a new package and the sheet updates with no Swift changes needed.
private struct LicensesSheet: View {
    let appInfo: AppInfo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Open Source Licenses")
                    .font(.title3.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Intro is UI chrome — separates the *legal verbatim*
                    // content (`Licenses-*.md`, intentionally English-only) from
                    // the *meta description* about it, which deserves to be
                    // localized like every other piece of UI text. Splitting
                    // it out keeps the markdown file free of locale switching
                    // while still letting Korean/Japanese/Vietnamese users
                    // read the framing sentence in their own language.
                    Text("\(appInfo.displayName) uses the following open source packages. Below is the original license each package publishes in its source repository.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    MarkdownView(markdown: Licenses.markdown)
                }
                .padding(20)
            }
        }
        .frame(width: 620, height: 540)
    }
}

