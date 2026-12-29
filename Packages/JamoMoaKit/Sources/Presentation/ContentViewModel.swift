import Domain
import Foundation
import Observation

/// Drives ``ContentView`` through the drop → review → convert flow.
///
/// Dropping items only *builds* a plan; nothing on disk changes until the user
/// converts — either a single item or the whole list.
@MainActor
@Observable
public final class ContentViewModel {
    public enum Phase: Equatable {
        case idle
        case loading
        case review(ReviewList)
    }

    /// What the screens draw — set from ``content`` whenever that changes.
    public private(set) var phase: Phase = .idle

    /// The flow in the Domain's values: the plan behind `.review`. The view model works on this; ``phase`` is its
    /// picture for the screens.
    private enum Content {
        case idle
        case loading
        case review(NormalizationPlan)
    }

    @ObservationIgnored private var content: Content = .idle {
        didSet {
            phase = switch content {
            case .idle: .idle
            case .loading: .loading
            case .review(let plan): .review(ReviewList(plan))
            }
            // A strip stays dismissed only while the list holds such names: a list that gets some again shows it again.
            // While more is being read, the list still holds what it held.
            if case .loading = content {} else {
                let stillDismissed = dismissedKeptForms.intersection(listedKeptForms)
                if stillDismissed != dismissedKeptForms { dismissedKeptForms = stillDismissed }
            }
            // The list let go of everything, so nothing in it can be renamed any more.
            if case .idle = content {
                for access in heldAccess { access.end() }
                heldAccess = []
                handedOver = []
            }
        }
    }
    /// The sandbox's access to what was put in the list, one per ``load(_:)`` — held until the list is empty, because a
    /// row can be converted at any time until then.
    @ObservationIgnored private var heldAccess: [HeldAccess] = []
    /// What the user put in the list, as it was handed over — the sandbox's access comes with these and covers what is
    /// inside them. Let go of with ``heldAccess``.
    @ObservationIgnored private var handedOver: [URL] = []
    /// The strips about names their volume decides the form of that the user dismissed.
    private var dismissedKeptForms = Set<KeptForm>()
    /// `true` while a rename (single or whole-list) is running.
    public private(set) var isApplying = false
    public private(set) var isDropTargeted = false

    /// Progress of the in-flight bulk operation: how many items have been
    /// attempted (`processed`) out of how many it will touch (`totalToProcess`).
    /// `totalToProcess <= 1` means a single-item op, so the count isn't shown.
    public private(set) var processed = 0
    public private(set) var totalToProcess = 0

    /// Bumps once each time a convert (single, selection or whole-list)
    /// finishes having changed at least one name — a run whose every rename
    /// failed isn't counted. An event of the app's that a feature from outside
    /// the repository may watch (the screens hand it over in the feature's
    /// place for it).
    public private(set) var conversionsCompleted = 0

    /// Files another app asked to open here ("Open in JamoMoa"), waiting for
    /// the list to be free — see ``requestOpen(_:)``.
    public private(set) var pendingOpenURLs: [URL] = []

    // MARK: Quick options
    //
    // In-UI toggles, kept in the settings so a preference set once sticks but
    // can still be flipped quickly without opening a Settings window. (Which
    // windows float is the screens' own state, not here.)

    /// When a folder is dropped, also walk into it and add its contents.
    public var addsFolderContentsRecursively: Bool {
        didSet { options.addsFolderContentsRecursively = addsFolderContentsRecursively }
    }

    /// When copying a name, copy the composed (NFC) form; when off, the
    /// decomposed (NFD) form.
    public var copiesComposedName: Bool {
        didSet { options.copiesComposedName = copiesComposedName }
    }

    /// When copying a file's name, include its extension (e.g. `한글.txt`);
    /// when off, strip it (`한글`). Has no effect on directories — they're
    /// always copied whole (``CopiedName``).
    public var copiesExtension: Bool {
        didSet { options.copiesExtension = copiesExtension }
    }

    private let buildPlan: BuildNormalizationPlanUseCase
    private let holdAccess: HoldAccessUseCase
    private let normalizePlan: NormalizePlanUseCase
    private let options: ConversionOptions
    private let copyNamesToClipboard: CopyNamesUseCase
    private let revealFiles: RevealFilesUseCase

    public init(
        buildPlan: BuildNormalizationPlanUseCase,
        holdAccess: HoldAccessUseCase,
        normalizePlan: NormalizePlanUseCase,
        options: ConversionOptions,
        copyNames: CopyNamesUseCase,
        revealFiles: RevealFilesUseCase
    ) {
        self.buildPlan = buildPlan
        self.holdAccess = holdAccess
        self.normalizePlan = normalizePlan
        self.options = options
        self.copyNamesToClipboard = copyNames
        self.revealFiles = revealFiles
        self.addsFolderContentsRecursively = options.addsFolderContentsRecursively
        self.copiesComposedName = options.copiesComposedName
        self.copiesExtension = options.copiesExtension
    }

    /// The plan currently on screen — `nil` while idle or loading.
    var visiblePlan: NormalizationPlan? {
        if case .review(let plan) = content { return plan }
        return nil
    }

    /// `true` while a use case is running; drops and actions are ignored then.
    public var isBusy: Bool {
        if case .loading = content { return true }
        return isApplying
    }

    public func dropTargetChanged(_ targeted: Bool) {
        isDropTargeted = targeted
    }

    /// Builds a plan for the dropped/opened URLs and merges it into the list,
    /// skipping anything already present (``NormalizationPlan/merging(_:walkedRoots:)``).
    /// Returns whether the list took them — not while it's busy, so a drop
    /// springs back instead of vanishing.
    @discardableResult
    public func load(_ urls: [URL]) -> Bool {
        guard !isBusy else { return false }
        guard !urls.isEmpty else { return true }
        let existing = visiblePlan ?? NormalizationPlan(items: [])
        content = .loading
        heldAccess.append(holdAccess(urls))
        handedOver += urls

        let buildPlan = self.buildPlan
        let recursesIntoFolders = addsFolderContentsRecursively
        Task {
            let built = await Task.detached(priority: .userInitiated) {
                buildPlan(urls, recursesIntoFolders: recursesIntoFolders)
            }.value
            content = .review(existing.merging(built, walkedRoots: urls))
        }
        return true
    }

    /// Queues files another app asked to open here. ``load(_:)`` ignores a drop
    /// while the list is busy, so a request that lands mid-operation waits
    /// instead of vanishing; ``startPendingOpen()`` loads it once the list is
    /// free.
    public func requestOpen(_ urls: [URL]) {
        pendingOpenURLs.append(contentsOf: urls)
    }

    /// Loads the waiting files if there are any and the list is free — exactly
    /// like a drop, so the quick options apply. Returns whether it did, so the
    /// screen can bring the window forward.
    @discardableResult
    public func startPendingOpen() -> Bool {
        guard !pendingOpenURLs.isEmpty, !isBusy else { return false }
        let urls = pendingOpenURLs
        pendingOpenURLs = []
        load(urls)
        return true
    }

    /// Clears the scan-failure banner. The unreadable items stay unreadable —
    /// this only acknowledges the warning; re-dropping the same path retries. A list that held nothing but the
    /// banner goes back to the empty drop zone.
    public func dismissScanFailures() {
        guard case .review(var plan) = content, !isApplying else { return }
        plan.scanFailures = []
        content = plan.isEmpty ? .idle : .review(plan)
    }

    /// What the list's rows say of their volumes.
    private var listedKeptForms: Set<KeptForm> {
        if case .review(let list) = phase { list.keptForms } else { [] }
    }

    /// The strips to show under the list, one for each thing to tell that the user hasn't dismissed — what a
    /// conversion offered there costs first.
    public var keptFormNotices: [KeptForm] {
        let listed = listedKeptForms
        return [.spellingsApart, .unsafeToRename, .storedComposed, .storedDecomposed].filter {
            listed.contains($0) && !dismissedKeptForms.contains($0)
        }
    }

    /// The user has read the strip about `form`. It stays away for as long as the list holds such names.
    public func dismissKeptFormNotice(_ form: KeptForm) {
        dismissedKeptForms.insert(form)
    }

    /// Whether **Compose All** can run now: something in the list to compose,
    /// and no run in flight. The button and ``composeAll()`` both go by it.
    public var canComposeAll: Bool {
        guard case .review(let list) = phase, !isApplying else { return false }
        return list.hasComposable
    }

    /// Whether **Decompose All** is offered — only once something composed can
    /// be taken back apart.
    public var offersDecomposeAll: Bool {
        guard case .review(let list) = phase else { return false }
        return list.hasDecomposable
    }

    /// Whether **Decompose All** can run now. The button and
    /// ``decomposeAll()`` both go by it.
    public var canDecomposeAll: Bool {
        offersDecomposeAll && !isApplying
    }

    /// Whether composing these rows — the table's selection — can run now: one
    /// of them is decomposed, and no run is in flight. The button and
    /// ``composeItems(_:)`` both go by it.
    public func canCompose(_ ids: Set<ItemRow.ID>) -> Bool {
        guard case .review(let list) = phase, !isApplying else { return false }
        return list.items.contains { ids.contains($0.id) && $0.offeredConversion == .compose }
    }

    /// Composes every decomposed (NFD) item in the list to NFC.
    public func composeAll() {
        guard canComposeAll, case .review(let plan) = content else { return }
        let normalizePlan = self.normalizePlan
        run(total: plan.composableCount) { onProgress in
            normalizePlan(plan, direction: .compose, onProgress: onProgress)
        }
    }

    /// Decomposes every composed (NFC) item in the list back to NFD. Works on any
    /// composed item, not only ones this app composed — the inverse is general.
    public func decomposeAll() {
        guard canDecomposeAll, case .review(let plan) = content else { return }
        let normalizePlan = self.normalizePlan
        run(total: plan.decomposableCount) { onProgress in
            normalizePlan(plan, direction: .decompose, onProgress: onProgress)
        }
    }

    /// Composes only the given items — the table's selection, in one `run` for the whole batch.
    public func composeItems(_ ids: Set<ItemRow.ID>) {
        guard canCompose(ids) else { return }
        convertItems(ids, direction: .compose)
    }

    /// Decomposes only the given items, back to NFD — the counterpart of ``composeItems(_:)``.
    public func decomposeItems(_ ids: Set<ItemRow.ID>) {
        convertItems(ids, direction: .decompose)
    }

    /// Drops the given items from the list. Nothing on disk is touched.
    public func removeItems(_ ids: Set<ItemRow.ID>) {
        guard case .review(var plan) = content, !isApplying else { return }
        plan.items.removeAll { ids.contains($0.id) }
        content = plan.isEmpty ? .idle : .review(plan)
    }

    /// Converts the eligible subset of `ids` in plan order (children before
    /// parents, same as whole-list runs — the use case rebases descendants
    /// after each directory rename either way). Ineligible ids (wrong form,
    /// neutral, unknown) are skipped: a selection is a filter, not a promise.
    private func convertItems(
        _ ids: Set<NormalizationItem.ID>,
        direction: NormalizationDirection
    ) {
        guard case .review(let plan) = content, !isApplying else { return }
        let eligibleIDs = plan.eligibleIDs(among: ids, for: direction)
        guard !eligibleIDs.isEmpty else { return }
        let normalizePlan = self.normalizePlan
        run(total: eligibleIDs.count) { onProgress in
            normalizePlan(plan, itemIDs: eligibleIDs, direction: direction, onProgress: onProgress)
        }
    }

    /// Clears the whole list and returns to the empty drop zone. Nothing on disk
    /// is touched. Not while the list is busy: what is being read would bring a list back.
    public func removeAll() {
        guard !isBusy else { return }
        content = .idle
    }

    /// Copies the rows' names — each shaped by the copy options
    /// (``copiesComposedName``, ``copiesExtension``) — in one clipboard write,
    /// one name per line.
    public func copyNames(_ rows: [ItemRow]) {
        guard !rows.isEmpty else { return }
        let names = rows.map { $0.copiedName(composed: copiesComposedName, includesExtension: copiesExtension) }
        copyNamesToClipboard(names)
        developerLog? { zip(rows, names).map { copyLine(original: $0.currentName, copied: $1) } }
    }

    /// What compressing these rows takes: each one whole, and a row inside another of them not again. `nil` when none of
    /// them is in the list, or while a run is renaming what is.
    public func compressionSource(of ids: Set<ItemRow.ID>) -> CompressionSource? {
        guard case .review(let plan) = content, !isApplying else { return nil }
        let items = plan.outermostItems(among: ids)
        guard !items.isEmpty else { return nil }
        return CompressionSource(files: items.map(\.url), handedOver: handedOver)
    }

    /// What the window's Compress button takes: the selected rows, or the whole list when none of its rows is
    /// selected.
    public func compressionSource(forSelection selection: Set<ItemRow.ID>) -> CompressionSource? {
        guard case .review(let plan) = content else { return nil }
        let listed = Set(plan.items.map(\.id))
        let selected = selection.intersection(listed)
        return compressionSource(of: selected.isEmpty ? listed : selected)
    }

    /// Shows the rows' files in Finder, every one of them selected.
    public func revealInFinder(_ rows: [ItemRow]) {
        guard !rows.isEmpty else { return }
        revealFiles(rows.map(\.url))
    }

    /// Append a "name copied" entry to the developer log. Records both sides
    /// of the operation:
    ///
    /// - `original` — the on-disk name as the row currently shows it (the
    ///   source the user clicked copy on).
    /// - `copied` — what actually landed on the pasteboard after the
    ///   `copiesComposedName` / `copiesExtension` quick options reshape it.
    ///
    /// Both sides go through ``NameDecomposition`` so an NFD form is rendered
    /// as visibly different from its NFC form (otherwise `[가] → [가]` would
    /// look like nothing happened). Each side is wrapped in `[ ]` so leading
    /// or trailing whitespace stays visible.
    private func copyLine(original: String, copied: String) -> DeveloperLogLine {
        let displayOriginal = NameDecomposition.of(original)?.spelledOut ?? original
        let displayCopied = NameDecomposition.of(copied)?.spelledOut ?? copied
        return .copied(original: displayOriginal, copied: displayCopied)
    }

    /// Where the developer log's lines go — set by the composition root.
    @ObservationIgnored public var developerLog: DeveloperLogWriter?

    // MARK: - Private

    /// Runs a use-case-producing closure off-main and republishes the resulting
    /// plan on the main actor. `isApplying` flips for the duration so the
    /// drop/convert/revert controls disable each other while one is in flight.
    ///
    /// Snapshots the pre-run items before dispatching so the post-run plan can
    /// be diffed against it for the developer log's lines, made while developer
    /// mode is on — only items whose state actually changed get logged, which
    /// makes a single-row convert in the middle of a large list produce exactly
    /// one log line, not N.
    private func run(
        total: Int,
        _ operation: @escaping @Sendable (_ onProgress: @escaping @Sendable (Int) -> Void) -> NormalizationPlan
    ) {
        let beforeItems: [NormalizationItem]
        if case .review(let plan) = content {
            beforeItems = plan.items
        } else {
            beforeItems = []
        }
        // Each item's form before the run — a run counts when one of them changed.
        let formsBefore: [NormalizationItem.ID: NormalizationItem.State]
        if case .review(let plan) = content {
            formsBefore = Dictionary(uniqueKeysWithValues: plan.items.map { ($0.id, $0.state) })
        } else {
            formsBefore = [:]
        }
        isApplying = true
        processed = 0
        totalToProcess = total
        // Strong on purpose: the run has to land its result in `content` and
        // clear `isApplying`. Only the progress pings stay weak — one can
        // still be in flight after the run has finished.
        Task { [self] in
            let result = await Task.detached(priority: .userInitiated) {
                operation { done in
                    Task { @MainActor [weak self] in self?.processed = done }
                }
            }.value
            developerLog? { stateChangeLines(from: beforeItems, to: result.items) }
            content = .review(result)
            isApplying = false
            totalToProcess = 0
            processed = 0
            if result.items.contains(where: { item in formsBefore[item.id].map { $0 != item.state } ?? false }) {
                conversionsCompleted += 1
            }
        }
    }

    private func stateChangeLines(
        from before: [NormalizationItem],
        to after: [NormalizationItem]
    ) -> [DeveloperLogLine] {
        let beforeByID = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        var lines: [DeveloperLogLine] = []
        for newItem in after {
            guard let old = beforeByID[newItem.id] else { continue }

            if old.state != newItem.state {
                switch (old.state, newItem.state) {
                case (.decomposed, .composed):
                    lines.append(.composed(from: nfdPath(of: old), to: nfcPath(of: newItem)))
                case (.composed, .decomposed):
                    lines.append(.decomposed(from: nfcPath(of: old), to: nfdPath(of: newItem)))
                default:
                    break
                }
            } else if let failure = newItem.failure,
                      old.failure != failure {
                // A failed op leaves the form unchanged, so the eligible
                // direction for that form tells us which way was attempted.
                let reason = FailureReason(failure)
                switch newItem.state {
                case .decomposed:
                    lines.append(.composeFailed(path: nfdPath(of: newItem), reason: reason))
                case .composed:
                    lines.append(.decomposeFailed(path: nfcPath(of: newItem), reason: reason))
                case .neutral:
                    break
                }
            }
        }
        // One batched write instead of thousands of synchronous per-item ones.
        return lines
    }

    /// Full path with the leaf rendered as the spelled-out NFD form via
    /// ``NameDecomposition``. The parent path is the same string either way —
    /// only the leaf carries the NFD/NFC distinction — so this collapses to
    /// `<parent>/<NFD spelled out>`. Without spelling the leaf out, the log
    /// would show two visually identical paths on either side of `→`.
    private func nfdPath(of item: NormalizationItem) -> String {
        let parent = item.url.deletingLastPathComponent().path
        let leaf = NameDecomposition.of(item.decomposedName)?.spelledOut ?? item.decomposedName
        return parent + "/" + leaf
    }

    /// Full path with the leaf in NFC form (`normalizedName`). Used for the
    /// "after convert" / "before revert" / "revert-failed" sides where the
    /// file is composed on disk.
    private func nfcPath(of item: NormalizationItem) -> String {
        let parent = item.url.deletingLastPathComponent().path
        return parent + "/" + item.normalizedName
    }
}
