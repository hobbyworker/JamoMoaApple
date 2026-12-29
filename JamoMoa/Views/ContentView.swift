import SwiftUI
import UniformTypeIdentifiers
import AppKit
import Presentation

/// `UserDefaults` keys for the Manual Convert window's own chrome settings —
/// view state, kept by the screens like ``WatchedFoldersWindowOption``. It
/// travels with a settings export because ``PortableViewState`` names it.
enum ManualConvertWindowOption {
    /// Keep the window floating above other apps' windows.
    static let alwaysOnTopKey = "option.keepsWindowAlwaysOnTop"
}

struct ContentView: View {
    @State private var viewModel: ContentViewModel
    /// The archives made from this window's rows, and from Finder's.
    private let compression: FileCompression
    @State private var isImporterPresented = false

    @AppStorage(ManualConvertWindowOption.alwaysOnTopKey)
    private var alwaysOnTop = false

    /// The table's row multi-selection — hosted here so the action bar's
    /// **Compose Selected** / **Remove Selected** buttons can target it.
    @State private var selection = Set<ItemRow.ID>()

    /// The user's curated set of quick-option rows for this window. Hoisted
    /// from the App so the in-window bar and the Settings ▸ Features
    /// checkboxes share it.
    var quickOptions: QuickOptionsSelection

    /// Which quick-action buttons this window's rows show, in order — also
    /// App-hoisted, so the table, the bar's editor, and Settings ▸ Features ▸
    /// Manual Convert all drive the same list.
    var rowActions: RowActionSelection

    /// The metadata columns' source — shared with the Watched Folders window.
    let fileDetails: FileDetails

    /// The tables' one expansion popup — shared with the Watched Folders window.
    let expansionPopup: ExpansionPopupPanel

    /// A feature from outside the repository, which may watch this window's finished conversions and have a button in
    /// its quick-options bar — nil in this repository's own build.
    let extraFeature: (any ExtraFeature)?

    /// Where this window's open state is kept between launches.
    let restoration: WindowRestoration

    /// The app's facts — here, where its site is.
    let appInfo: AppInfo

    init(
        viewModel: ContentViewModel,
        compression: FileCompression,
        quickOptions: QuickOptionsSelection,
        rowActions: RowActionSelection,
        fileDetails: FileDetails,
        expansionPopup: ExpansionPopupPanel,
        extraFeature: (any ExtraFeature)?,
        restoration: WindowRestoration,
        appInfo: AppInfo
    ) {
        _viewModel = State(initialValue: viewModel)
        self.compression = compression
        self.quickOptions = quickOptions
        self.rowActions = rowActions
        self.fileDetails = fileDetails
        self.expansionPopup = expansionPopup
        self.extraFeature = extraFeature
        self.restoration = restoration
        self.appInfo = appInfo
    }

    var body: some View {
        // Read the real content height so ``QuickOptionsBar`` can cap its
        // expandable list against the space actually available — otherwise a
        // long curated list overruns the window's fixed bottom and clips.
        GeometryReader { geo in
            VStack(spacing: 0) {
                content
                CompressionStrip(compression: compression)
                Divider()
                QuickOptionsBar(
                    viewModel: viewModel,
                    selection: quickOptions,
                    rowActions: rowActions,
                    availableHeight: geo.size.height,
                    settingsDestination: .manualConvert,
                    extraFeature: extraFeature
                )
            }
        }
        // Minimum only. The size a fresh window *opens* at is the scene's
        // `.defaultSize` — an ideal here doesn't reach the window, because
        // this body is rooted in a `GeometryReader`, which has no intrinsic
        // size of its own and simply takes whatever it is offered (measured:
        // `idealHeight` left the window at its 380 floor).
        .frame(minWidth: 460, minHeight: 380)
        .background(WindowConfigurator(keepsOnTop: alwaysOnTop))
        .background(ArchiveDestinationPrompt(
            compression: compression,
            isReady: compression.isReadyToAsk && restoration.hasOpenedLaunchWindows))
        .background(WindowOpenStateTracker(windowID: WindowID.main, restoration: restoration,
                                           suppressesLaunchAutoOpen: true))
        .dropDestination(for: URL.self) { urls, _ in
            // While a scan/convert is in flight the list doesn't take the drop
            // — `false` has Finder spring it back instead of playing the
            // accepted animation over a silently discarded batch.
            viewModel.load(urls)
        } isTargeted: { targeted in
            viewModel.dropTargetChanged(targeted)
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            // `.folder` by name: the panel lets a folder be picked only when it is among the types.
            allowedContentTypes: [.item, .folder],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                viewModel.load(urls)
            }
        }
        // A feature from outside the repository may watch the count of finished
        // conversions — the app's event, counted by the view model — from here:
        // the window lives as long as the count matters. Without one there is
        // nothing behind the window.
        .background {
            if let observer = extraFeature?.observer(conversionsCompleted: viewModel.conversionsCompleted) {
                observer
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch viewModel.phase {
        case .idle:
            DropZoneView(isTargeted: viewModel.isDropTargeted, onOpen: askForFiles)

        case .loading:
            ProgressView("Loading…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .review(let plan):
            PlanListView(
                plan: plan,
                isBusy: viewModel.isBusy,
                offersToCompress: compression.offersToCompress,
                copiesComposedName: viewModel.copiesComposedName,
                selection: $selection,
                onCompose: { viewModel.composeItems($0) },
                onDecompose: { viewModel.decomposeItems($0) },
                onRemove: { viewModel.removeItems($0) },
                onCompress: { compress(viewModel.compressionSource(of: $0)) },
                onCopyNames: { viewModel.copyNames($0) },
                onReveal: { viewModel.revealInFinder($0) },
                details: fileDetails,
                expansionPopup: expansionPopup,
                rowActions: rowActions.items
            )
            if !plan.scanFailures.isEmpty {
                ScanFailureBanner(failures: plan.scanFailures) {
                    viewModel.dismissScanFailures()
                }
            }
            ForEach(viewModel.keptFormNotices, id: \.self) { form in
                KeptFormNotice(form: form, place: .list, learnMoreURL: appInfo.page("support/volumes")) {
                    viewModel.dismissKeptFormNotice(form)
                }
            }
            Divider()
            actionBar(for: plan)
        }
    }

    /// One line, two, or three — as many as every button's words need, since buttons cut short all look alike.
    private func actionBar(for plan: ReviewList) -> some View {
        // The table rows the current selection actually refers to (stale ids
        // of removed rows may linger in the set — harmless, filtered here).
        let selectedItems = plan.items.filter { selection.contains($0.id) }

        return ViewThatFits(in: .horizontal) {
            // Closer together first: selecting a row adds two buttons, and shouldn't fold the bar if it needn't.
            ForEach([12.0, 8.0], id: \.self) { spacing in
                HStack(spacing: spacing) {
                    status(of: plan)
                    Group {
                        selectionButtons(selectedItems)
                        listButtons
                        conversionButtons
                    }
                    .fixedSize()
                }
            }
            VStack(alignment: .trailing, spacing: 8) {
                listLine(for: plan)
                HStack(spacing: 12) {
                    selectionButtons(selectedItems)
                    conversionButtons
                }
            }
            // Near the narrowest window those four don't fit one line, whatever the language.
            VStack(alignment: .trailing, spacing: 8) {
                listLine(for: plan)
                HStack(spacing: 12) { selectionButtons(selectedItems) }
                HStack(spacing: 12) { conversionButtons }
            }
        }
        .padding(12)
    }

    /// The first line of a folded bar.
    private func listLine(for plan: ReviewList) -> some View {
        HStack(spacing: 12) {
            status(of: plan)
            listButtons
                .fixedSize()
        }
    }

    private func status(of plan: ReviewList) -> some View {
        HStack(spacing: 12) {
            if viewModel.isApplying {
                ProgressView()
                    .controlSize(.small)
            }
            TwoLineText {
                Text(statusText(for: plan))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        // Wraps onto a second line before the buttons do — not a third: three lines are as tall as the folded bar,
        // which keeps the counts readable.
        .frame(minWidth: 96, maxWidth: .infinity, alignment: .leading)
    }

    /// Shows the open panel. Asked for while another sheet is up — as VoiceOver can — it is never shown and stays asked
    /// for, and the button would do nothing from then on: it is asked for anew each time.
    private func askForFiles() {
        isImporterPresented = false
        DispatchQueue.main.async { isImporterPresented = true }
    }

    /// What is done with the list, whatever the names are like.
    @ViewBuilder
    private var listButtons: some View {
        Button("Remove All") { viewModel.removeAll() }
            .disabled(viewModel.isBusy)
        Button("Open…", action: askForFiles)
            .disabled(viewModel.isBusy)
        // A picture, not a word: the bar's words are about the names on disk,
        // which this leaves alone.
        Button {
            compress(viewModel.compressionSource(forSelection: selection))
        } label: {
            Image(systemName: "doc.zipper")
        }
        .help("Make a zip whose names read right on Windows too. The files here stay as they are.")
        .accessibilityLabel(Text("Compress…"))
        .disabled(viewModel.isBusy || !compression.offersToCompress)
    }

    /// Selection-scoped pair — only surfaces while rows are selected (the table's context menu covers the rarer
    /// selection actions like Decompose).
    @ViewBuilder
    private func selectionButtons(_ selectedItems: [ItemRow]) -> some View {
        if !selectedItems.isEmpty {
            Button("Remove Selected (\(selectedItems.count))") {
                viewModel.removeItems(selection)
                selection.removeAll()
            }
            .disabled(viewModel.isBusy)
            Button("Compose Selected (\(selectedItems.count))") {
                viewModel.composeItems(selection)
            }
            .disabled(!viewModel.canCompose(selection))
        }
    }

    @ViewBuilder
    private var conversionButtons: some View {
        // Only surfaces once there's something composed to take back apart —
        // keeps the bar uncluttered the rest of the time. Decompose is the
        // "un-fixing" direction, so it's the secondary action; Compose All
        // is the keyboard default (the forward fix is the frequent one).
        if viewModel.offersDecomposeAll {
            Button("Decompose All") { viewModel.decomposeAll() }
                .disabled(!viewModel.canDecomposeAll)
        }
        Button("Compose All") { viewModel.composeAll() }
            .keyboardShortcut(.defaultAction)
            .disabled(!viewModel.canComposeAll)
    }

    private func compress(_ source: CompressionSource?) {
        guard let source else { return }
        compression.request(source)
    }

    private func statusText(for plan: ReviewList) -> String {
        // `Text(String)` doesn't localize, so each part is resolved through the
        // String Catalog explicitly with `String(localized:)`.
        if viewModel.isApplying {
            if viewModel.totalToProcess > 1 {
                return String(localized: "Working… (\(viewModel.processed)/\(viewModel.totalToProcess))")
            }
            return String(localized: "Working…")
        }

        var parts = [String(localized: "\(plan.items.count) total")]
        if plan.composableCount > 0 {
            parts.append(String(localized: "\(plan.composableCount) to compose"))
        }
        if plan.failedCount > 0 {
            parts.append(String(localized: "\(plan.failedCount) failed"))
        }
        return parts.joined(separator: " · ")
    }
}

/// A text that asks for as little width as keeps it to two lines, however long its words are — a plain `Text` asks for
/// the width of one line, and a fixed width suits only some languages and counts. Given a width, it is the text as ever.
private struct TwoLineText: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let text = subviews.first else { return .zero }
        guard proposal.width == nil else { return text.sizeThatFits(proposal) }
        let width = Self.narrowestWidth(of: text)
        return CGSize(width: width, height: text.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin,
                              proposal: ProposedViewSize(width: proposal.width ?? bounds.width, height: proposal.height))
    }

    /// Found by halving: the text only gets shorter as it gets wider.
    private static func narrowestWidth(of text: LayoutSubview) -> CGFloat {
        let oneLine = text.sizeThatFits(.unspecified)
        var tooNarrow: CGFloat = 0
        var enough = oneLine.width.rounded(.up)
        while enough - tooNarrow > 1 {
            let middle = ((tooNarrow + enough) / 2).rounded()
            // Two lines are twice the height, give or take the rounding; three are a whole line more.
            if text.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height < oneLine.height * 2.5 {
                enough = middle
            } else {
                tooNarrow = middle
            }
        }
        return enough
    }
}

/// Warning strip shown between the list and the action bar when the preview
/// walk couldn't read something (EACCES folder, vanished file…). Without it an
/// unreadable folder is indistinguishable from an empty one. A popover lists
/// each failed path with its reason; ✕ acknowledges the warning (the entries
/// stay unreadable — re-dropping the same path retries).
private struct ScanFailureBanner: View {
    let failures: [ScanProblem]
    let onDismiss: () -> Void

    @State private var showsDetails = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text("Couldn't read \(failures.count) item(s)")
                .font(.callout)
            Button("Details") { showsDetails = true }
                .buttonStyle(.link)
                .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                    details
                }

            Spacer()

            Button { onDismiss() } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Dismiss")
            .accessibilityLabel(Text("Dismiss"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.yellow.opacity(0.12))
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(failures) { failure in
                    VStack(alignment: .leading, spacing: 2) {
                        // Both lines are runtime strings — the path, where there is one to name, and the reason in
                        // words already.
                        if let path = failure.path {
                            Text(verbatim: path)
                                .font(.callout)
                                .textSelection(.enabled)
                        }
                        Text(verbatim: failure.failure.text)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 300, maxWidth: 480, maxHeight: 280)
    }
}

