import SwiftUI
import AppKit
import Presentation

/// The **Watched Folders** window: folder list on the left, the selected
/// folder's Finder-synced contents on the right. A viewer only — the engine
/// (``WatchedFolderCoordinator``) watches and auto-composes with this window
/// closed just the same; everything shown here is the engine's published
/// state, so the list updates live as Finder (or the engine's own renames)
/// change the folder.
///
/// Dropping files anywhere on the detail side **copies** them into the
/// selected folder (unlike the main window, which only *references* dropped
/// items) — the auto-compose pass then fixes their names moments later.
struct WatchedFoldersView: View {
    var coordinator: WatchedFolderCoordinator
    /// Same instance the main window uses — for the copy-shaping quick options
    /// (`copiesComposedName` / `copiesExtension`), copying and revealing, so a
    /// name copied from either window obeys the same preferences.
    var viewModel: ContentViewModel
    /// The metadata columns' source — shared with the main window.
    let fileDetails: FileDetails
    /// The tables' one expansion popup — shared with the main window.
    let expansionPopup: ExpansionPopupPanel
    /// This window's own bar selection (``QuickOptionsSelection/watchedBar(lists:)``)
    /// — curated by the checkboxes in Settings ▸ Features ▸ Watched Folders.
    var quickOptions: QuickOptionsSelection
    /// This window's own row-action list (copy / reveal — no convert or
    /// remove; see ``RowAction/watchedCatalog``).
    var rowActions: RowActionSelection
    /// A feature from outside the repository, which may have a button in this window's quick-options bar — nil in this
    /// repository's own build.
    let extraFeature: (any ExtraFeature)?
    /// The app's name, for the empty state's sentence, and where its site is.
    let appInfo: AppInfo
    /// Where this window's open state is kept between launches.
    let restoration: WindowRestoration

    @State private var selectedFolderID: UUID?

    /// This window's own "always on top" flag — independent of the main
    /// window's (``ManualConvertWindowOption/alwaysOnTopKey``), same per-window
    /// pattern as the log window.
    @AppStorage(WatchedFoldersWindowOption.alwaysOnTopKey)
    private var alwaysOnTop = false

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                if coordinator.warnsListIsNotKept {
                    listNotKeptBanner
                    Divider()
                } else if coordinator.unreadableFolderCount > 0 {
                    foldersNotReadBanner
                    Divider()
                }
                HStack(spacing: 0) {
                    sidebar
                    Divider()
                    detail
                }
                Divider()
                QuickOptionsBar(
                    viewModel: viewModel,
                    selection: quickOptions,
                    rowActions: rowActions,
                    availableHeight: geo.size.height,
                    settingsDestination: .watchedFolders,
                    extraFeature: extraFeature
                )
            }
        }
        .frame(minWidth: 680, minHeight: 440)
        .background(WindowConfigurator(keepsOnTop: alwaysOnTop))
        .background(WindowOpenStateTracker(windowID: WindowID.watchedFolders, restoration: restoration))
        .onAppear { ensureSelection() }
        .onChange(of: coordinator.folders) { ensureSelection() }
        // A Command-click on the selected row takes the selection away. With folders in the list the other side would
        // say there are none: the row stays selected.
        .onChange(of: selectedFolderID) { previous, current in
            if current == nil, let previous, coordinator.folder(previous) != nil {
                selectedFolderID = previous
            } else {
                ensureSelection()
            }
        }
        // A folder picked in the panel that couldn't be added — what to tell is the coordinator's.
        .alert(Text(verbatim: coordinator.addFailure?.title ?? ""),
               isPresented: Binding(get: { coordinator.addFailure != nil },
                                    set: { if !$0 { coordinator.dismissAddFailure() } }),
               presenting: coordinator.addFailure) { _ in
        } message: { failure in
            Text(verbatim: failure.message)
        }
    }

    /// The kept list couldn't be read — the same strip as a folder that can't be accessed, across the window: there is
    /// nothing to dismiss while the run lasts.
    private var listNotKeptBanner: some View {
        warningBanner(Text("The saved list of watched folders can't be read. Folders you add now are watched until you quit the app and aren't saved to the list."))
    }

    /// Some folders of the saved list couldn't be read while the rest could.
    private var foldersNotReadBanner: some View {
        warningBanner(Text("\(coordinator.unreadableFolderCount) folder(s) in the saved list of watched folders can't be read. They stay in the list, but aren't watched."))
    }

    private func warningBanner(_ text: Text) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            text
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }

    /// Keep something sensible selected as folders come and go.
    private func ensureSelection() {
        if let id = selectedFolderID, coordinator.folder(id) != nil { return }
        selectedFolderID = coordinator.folders.first?.id
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selectedFolderID) {
                ForEach(coordinator.folders) { folder in
                    FolderSidebarRow(folder: folder,
                                     status: coordinator.status(of: folder.id))
                        .tag(folder.id)
                }
            }
            .listStyle(.sidebar)

            Divider()

            HStack(spacing: 0) {
                Button { pickFolder() } label: {
                    listEditSymbol("plus")
                }
                .help("Add Watched Folder…")
                .accessibilityLabel(Text("Add Watched Folder…"))

                Button {
                    if let id = selectedFolderID { coordinator.removeFolder(id) }
                } label: {
                    listEditSymbol("minus")
                }
                .disabled(selectedFolderID == nil)
                .help("Remove from list")
                .accessibilityLabel(Text("Remove from list"))

                Spacer()
            }
            .buttonStyle(.borderless)
            .padding(2)
        }
        .frame(width: 220)
    }

    /// The label of a button at the foot of the list, with room to click. A borderless button takes clicks only where
    /// its label is, and a minus sign alone is a line three points high.
    private func listEditSymbol(_ name: String) -> some View {
        Image(systemName: name)
            .frame(width: 20, height: 18)
            .contentShape(Rectangle())
    }

    /// `NSOpenPanel` is what grants the sandbox access that makes the
    /// security-scoped bookmark creatable — a folder can only ever enter the
    /// watch list through here.
    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Choose a folder to watch")
        panel.prompt = String(localized: "Add")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let id = coordinator.addFolder(at: url) {
            selectedFolderID = id
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let id = selectedFolderID, coordinator.folder(id) != nil {
            FolderDetailView(coordinator: coordinator,
                             folderID: id,
                             viewModel: viewModel,
                             fileDetails: fileDetails,
                             expansionPopup: expansionPopup,
                             rowActions: rowActions.items,
                             appInfo: appInfo)
        } else {
            emptyState
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.gearshape")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No watched folders")
                .font(.headline)
            Text("Add a folder and \(appInfo.displayName) will automatically compose file names added to it.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                pickFolder()
            } label: {
                Label("Add Watched Folder…", systemImage: "plus")
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// `UserDefaults` keys for the Watched Folders window's own chrome settings.
/// Plain defaults (no view model) — the same pattern as
/// `DeveloperModeKey.logWindowAlwaysOnTop`. The "always on top" flag travels
/// with a settings export because ``PortableViewState`` names it.
enum WatchedFoldersWindowOption {
    /// Per-window "always on top", independent of the main window's flag.
    static let alwaysOnTopKey = "option.watchedFolders.alwaysOnTop"

    /// Whether the recent-activity feed is expanded. Deliberately **not** in
    /// ``PortableViewState`` (nor under the `option.` namespace the settings
    /// file carries for the app's options): a disclosure triangle's position
    /// is view state, like a column width — worth remembering on this Mac,
    /// not worth carrying to another one. A reset still clears it (the
    /// domain goes whole).
    static let activityExpandedKey = "watchedFolders.activityExpanded"
}

/// One sidebar row: status dot + display name; the raw path rides in the
/// tooltip.
private struct FolderSidebarRow: View {
    let folder: WatchedFolderRow
    let status: WatchedFolderCoordinator.FolderStatus

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .accessibilityLabel(statusLabel)
            Text(folder.displayName)
                .lineLimit(1)
        }
        .help(Text(verbatim: folder.lastKnownPath))
    }

    private var statusColor: Color {
        switch status {
        case .watching:         .green
        case .opening, .paused: .secondary
        case .broken, .notFollowed: .orange
        case .volumeKeepsNames: .yellow
        }
    }

    private var statusLabel: Text {
        switch status {
        case .watching:         Text("Watching")
        case .opening:          Text("Opening the folder…")
        case .paused:           Text("Paused")
        case .broken:           Text("This folder can't be accessed. It may have been deleted or moved, or its server or disk isn't connected.")
        case .notFollowed:      Text("Changes in this folder can't be followed right now, so names aren't composed as files arrive. Rescan composes them.")
        case .volumeKeepsNames(let form): Text(KeptFormNotice.title(of: form, in: .watchedFolder))
        }
    }
}

/// The right-hand side for one folder: header (name, path, toggles, rescan),
/// the live contents list, a recent-activity feed, and the drop-to-copy
/// target covering the whole thing.
private struct FolderDetailView: View {
    /// Whether the recent-activity feed is expanded. Collapsed by default:
    /// reading the old names is the rare errand, and once expanded it stays
    /// that way.
    @AppStorage(WatchedFoldersWindowOption.activityExpandedKey)
    private var isActivityExpanded = false

    var coordinator: WatchedFolderCoordinator
    let folderID: UUID
    var viewModel: ContentViewModel
    let fileDetails: FileDetails
    let expansionPopup: ExpansionPopupPanel
    /// Read from the window's ``RowActionSelection`` so a change in the bar
    /// or in Settings re-renders the table.
    let rowActions: [RowAction]
    let appInfo: AppInfo

    @State private var isDropTargeted = false

    /// Table multi-selection — context-menu/double-click targets (this
    /// window has no selection-scoped bar actions; copy and reveal are
    /// already multi-aware in the table itself).
    @State private var tableSelection = Set<ItemRow.ID>()

    var body: some View {
        if let folder = coordinator.folder(folderID) {
            content(for: folder)
        }
    }

    private func content(for folder: WatchedFolderRow) -> some View {
        let status = coordinator.status(of: folderID)
        let plan = coordinator.latestPlans[folderID]

        return VStack(spacing: 0) {
            header(for: folder)
            Divider()

            if status == .broken {
                brokenBanner
            } else if status == .notFollowed {
                notFollowedBanner
            }
            // Followed, and taking drops — its names are left as they are.
            if let form = coordinator.volumeNotice(of: folderID) {
                KeptFormNotice(form: form, place: .watchedFolder, learnMoreURL: appInfo.page("support/volumes"))
            }
            if let plan, !plan.scanFailures.isEmpty {
                scanFailureStrip(plan.scanFailures)
            }

            itemList(plan)

            activityFeed

            Divider()
            statusBar(for: folder, plan: plan)
        }
        // The whole detail side is the copy-in target — visually acknowledged
        // by the accent ring below.
        .dropDestination(for: URL.self) { urls, _ in
            guard coordinator.acceptsDrops(into: folderID) else { return false }
            coordinator.copyItems(urls, into: folderID)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .padding(3)
            }
        }
    }

    private func header(for folder: WatchedFolderRow) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(folder.displayName)
                        .font(.headline)
                    Text(verbatim: folder.lastKnownPath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Rescan") {
                    coordinator.rescan(folderID)
                }
                .disabled(!coordinator.canRescan(folderID))
            }

            HStack(spacing: 16) {
                Toggle("Watch this folder", isOn: Binding(
                    get: { coordinator.folder(folderID)?.isEnabled ?? false },
                    set: { coordinator.setEnabled($0, for: folderID) }
                ))
                Toggle("Include subfolders", isOn: Binding(
                    get: { coordinator.folder(folderID)?.recursesIntoSubfolders ?? true },
                    set: { coordinator.setRecursesIntoSubfolders($0, for: folderID) }
                ))
                .disabled(!coordinator.canChangeSubfolders(folderID))
            }
            .toggleStyle(.checkbox)
        }
        .padding(12)
    }

    private var brokenBanner: some View {
        retryBanner(Text("This folder can't be accessed. It may have been deleted or moved, or its server or disk isn't connected."))
    }

    /// The folder is open, and the system started no watch on it.
    private var notFollowedBanner: some View {
        retryBanner(Text("Changes in this folder can't be followed right now, so names aren't composed as files arrive. Rescan composes them."))
    }

    private func retryBanner(_ text: Text) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            text
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if coordinator.canReopen(folderID) {
                Button("Try Again") {
                    coordinator.reopen(folderID)
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12))
    }

    /// Same shape as the main window's scan-failure banner, minus the dismiss
    /// button — the strip refreshes with every scan, so it clears itself the
    /// moment the folder scans clean.
    private func scanFailureStrip(_ failures: [ScanProblem]) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text("Couldn't read \(failures.count) item(s)")
                .font(.callout)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.yellow.opacity(0.12))
        .help(Text(verbatim: failures.map { [$0.path, $0.failure.text].compactMap { $0 }.joined(separator: " — ") }
            .joined(separator: "\n")))
    }

    @ViewBuilder
    private func itemList(_ plan: ReviewList?) -> some View {
        let items = plan?.items ?? []
        if items.isEmpty, coordinator.status(of: folderID) == .opening {
            VStack(spacing: 8) {
                ProgressView()
                Text("Opening the folder…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("If it's on a server that isn't connected, this can take a while.")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty, !coordinator.acceptsDrops(into: folderID) {
            // Paused, or not to be opened: nothing to list, and nothing can be dropped here.
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Drop files here to copy them into this folder")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // The shared Finder-style table — no convert/remove actions here
            // (the list mirrors the disk, and the watcher would immediately
            // re-compose a decompose), copy + reveal only. Its column layout
            // persists separately from the manual window's.
            NormalizationTable(
                items: items,
                isBusy: false,
                copiesComposedName: viewModel.copiesComposedName,
                selection: $tableSelection,
                onCopyNames: { viewModel.copyNames($0) },
                onReveal: { viewModel.revealInFinder($0) },
                details: fileDetails,
                expansionPopup: expansionPopup,
                includesPathColumn: false,
                rowActions: rowActions,
                customizationKey: "table.columns.watched",
                sortKey: "table.sort.watched"
            )
        }
    }

    /// The recent-activity feed — **one line collapsed, the full list
    /// expanded**.
    ///
    /// It used to be an always-open 130pt block wedged between the file list
    /// and the status bar, and since it only exists once something has been
    /// converted, the list would suddenly lose a third of its height the
    /// moment the folder did its job. Collapsed it costs ~30pt and still
    /// carries the newest entry inline, so "what just happened" stays visible
    /// without the window rearranging itself to say it.
    ///
    /// Hiding it away entirely was the alternative and was rejected: with no
    /// review list on the automatic path, this feed and the (off-by-default)
    /// developer log are the only places the *pre-change* name survives.
    @ViewBuilder
    private var activityFeed: some View {
        let entries = coordinator.activity[folderID] ?? []
        if !entries.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                activityHeader(latest: entries.first)
                if isActivityExpanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(entries) { entry in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Text(entry.date, style: .time)
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                    // Runtime text (names, error reasons) —
                                    // already assembled localized; verbatim here.
                                    Text(verbatim: entry.kind.text)
                                        .font(.caption)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 96)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .animation(.easeInOut(duration: 0.2), value: isActivityExpanded)
            // A group of its own from the start. Collapsed, the strip holds one button, and SwiftUI makes the two one
            // element — which then stays one when the lines appear, spread over them, and VoiceOver finds no lines.
            .accessibilityElement(children: .contain)
            // Right-click anywhere on the strip, collapsed or open. No visible
            // button: the collapsed form is one line, and a trash icon on it
            // would compete with the entry it is there to show. Clearing the
            // last entry takes the whole strip away and the file list gets the
            // room back.
            .contextMenu {
                Button("Clear Activity") {
                    coordinator.clearActivity(for: folderID)
                }
            }
        }
    }

    /// The always-present row: disclosure chevron, title, and — while
    /// collapsed — the newest entry beside it. Same chevron idiom as
    /// ``QuickOptionsBar``'s header, so the two collapsible strips in this
    /// window read as one thing.
    private func activityHeader(latest: WatchedFolderCoordinator.Activity?) -> some View {
        Button {
            isActivityExpanded.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isActivityExpanded ? 90 : 0))
                Text("Recent Activity")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !isActivityExpanded, let latest {
                    Text(latest.date, style: .time)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    // Middle truncation, not tail: a rename entry is
                    // `old → new`, and the end is the half the user is
                    // checking.
                    Text(verbatim: latest.kind.text)
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            // The whole strip is the target, not just the words.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Recent Activity")
        .spoken(asDisclosureOf: "Recent Activity", isExpanded: isActivityExpanded)
    }

    private func statusBar(for folder: WatchedFolderRow, plan: ReviewList?) -> some View {
        HStack(spacing: 8) {
            if coordinator.isScanning(folderID) || coordinator.status(of: folderID) == .opening {
                ProgressView()
                    .controlSize(.small)
            }
            Text("\(plan?.items.count ?? 0) total")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
            if coordinator.acceptsDrops(into: folderID) {
                Text("Drop files here to copy them into this folder")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

