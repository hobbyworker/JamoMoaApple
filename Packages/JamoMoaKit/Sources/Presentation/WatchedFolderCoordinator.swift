import Domain
import Foundation
import Observation

/// One watched folder as the screens draw it.
public nonisolated struct WatchedFolderRow: Identifiable, Sendable, Equatable {
    public let id: UUID
    public let isEnabled: Bool
    public let recursesIntoSubfolders: Bool
    public let lastKnownPath: String
    /// The folder's leaf, composed for display (the raw path may carry NFD
    /// bytes — showing those is the app's whole complaint) and as Finder shows it.
    public let displayName: String

    init(_ folder: WatchedFolder) {
        id = folder.id
        isEnabled = folder.isEnabled
        recursesIntoSubfolders = folder.recursesIntoSubfolders
        lastKnownPath = folder.lastKnownPath
        displayName = ShownName.of(NameForm.composed((folder.lastKnownPath as NSString).lastPathComponent))
    }
}

/// The watched-folder engine: runs the folder list (``WatchedFolders``), keeps
/// one live filesystem watch per enabled folder, and auto-composes whatever
/// lands in them. Runs for the app's whole lifetime, window or no window — the
/// **Watched Folders** window is only a viewer over this state.
///
/// Pipeline per event (or manual rescan): hop off-main → one pass of
/// ``ScanWatchedFolderUseCase`` → publish the post-state plan for the viewer.
/// The event is only a trigger; the rescan is the truth. Our own renames fire
/// one more event, but that rescan finds nothing composable and stays
/// **silent** — convergence is the loop guard, no event filtering needed.
@MainActor
@Observable
public final class WatchedFolderCoordinator {
    /// How a folder row should present itself.
    public enum FolderStatus: Equatable {
        /// Enabled and its bookmark resolved — the watch is live.
        case watching
        /// Enabled and its watch live, but nothing is composed: its volume has its own way with names — the one the
        /// value says. The list still follows the folder.
        case volumeKeepsNames(KeptForm)
        /// Enabled, and the system is still finding it — for a folder on a server that isn't connected, for as long
        /// as connecting takes.
        case opening
        /// Present but disabled — kept in the list, nothing runs.
        case paused
        /// Bookmark resolution failed (folder deleted, volume gone…).
        case broken
        /// Enabled and open, but the system started no watch on it: nothing tells when it changes, so nothing is
        /// composed as files arrive. It can still be scanned on request, and takes drops.
        case notFollowed
    }

    /// One line in a folder's recent-activity feed. The auto path has no
    /// review list, so this — plus the developer log — is the record of what
    /// was converted (including the original decomposed name, spelled out).
    public struct Activity: Identifiable, Sendable, Equatable {
        /// What happened, as values — the screen words it. The names are as Finder shows them.
        public enum Kind: Sendable, Equatable {
            /// The decomposed side spelled out (see ``NameDecomposition``).
            case composed(oldName: String, newName: String)
            case composeFailed(name: String, reason: FailureReason)
            case copied(count: Int, folderName: String)
            /// Sockets, pipes and devices in what was copied, passed over: they have no contents.
            case leftOutOfCopy(count: Int)
            case copyFailed(name: String, reason: FailureReason)
        }

        public let id: UUID
        public let date: Date
        public let kind: Kind
    }

    /// Notification hook — injected, so tests can assert "no-op rescans stay
    /// silent" without a notification center.
    public typealias Notifier = @MainActor (_ result: ConversionResult, _ folderName: String) -> Void

    private static let activityCap = 50

    /// A folder the user picked that couldn't be added — what the window tells.
    public struct AddFailure: Sendable, Equatable {
        /// The folder's name, composed for display and as Finder shows it.
        public let folderName: String
        public let reason: FailureReason
    }

    /// The folders, in user order, as the screens draw them.
    public private(set) var folders: [WatchedFolderRow] = []
    /// Whether the window tells that the kept list couldn't be read: it shows no folders from it, and a folder added
    /// now is watched until the app quits but not kept — nothing is written over what couldn't be read. For the whole
    /// run, unless ``rereadList()`` finds a list it can read.
    public private(set) var warnsListIsNotKept: Bool
    /// How many folders of the kept list couldn't be read while the rest could — for the window to tell. They stay in
    /// the list as they were written, and aren't watched.
    public private(set) var unreadableFolderCount: Int
    /// The last folder that couldn't be added, for the window to tell — `nil` when there is nothing to tell.
    /// ``dismissAddFailure()`` clears it once the user has seen it.
    public private(set) var addFailure: AddFailure?
    /// Latest scan result per folder, rows in path order — the viewer's list
    /// *is* this plan (post-compose state), so the auto-convert and the
    /// Finder-synced view are one pipeline.
    public private(set) var latestPlans: [UUID: ReviewList] = [:]
    /// Each folder's last pass as the Domain made it — the identities the next pass keeps for the same files.
    private var lastPasses: [UUID: NormalizationPlan] = [:]
    /// Folders whose bookmark failed to resolve this session.
    private(set) var brokenFolderIDs: Set<UUID> = []
    /// The open folders the system started no watch on (``FolderStatus/notFollowed``).
    private(set) var unfollowedFolderIDs: Set<UUID> = []
    /// What there is to tell of each folder's volume, from its last pass: why the pass left the names there alone.
    private(set) var volumeForms: [UUID: KeptForm] = [:]
    /// Newest-first recent activity per folder, capped at ``activityCap``.
    public private(set) var activity: [UUID: [Activity]] = [:]
    /// In-flight scan chain per folder (also the UI's "scanning" signal, and
    /// what tests await for determinism).
    private(set) var scanTasks: [UUID: Task<Void, Never>] = [:]
    /// Folders being opened (``activate(_:)``).
    private(set) var openings: [UUID: Task<Void, Never>] = [:]

    /// The list itself, as the Domain keeps it.
    private var list: [WatchedFolder] = [] {
        didSet { folders = list.map(WatchedFolderRow.init) }
    }
    /// The folders waiting for a pass — and whether the user asked for it (``ScanWatchedFolderUseCase``).
    private var pendingScans: [UUID: Bool] = [:]
    private var resolvedURLs: [UUID: URL] = [:]
    private var observations: [UUID: FolderWatch] = [:]
    /// The sandbox access each open folder holds for its watch's lifetime,
    /// given back in ``endAccess(_:)``.
    private var accesses: [UUID: HeldAccess] = [:]
    private var hasStarted = false

    private let library: WatchedFolders
    private let scan: ScanWatchedFolderUseCase
    private let copy: CopyIntoFolderUseCase
    private let now: @Sendable () -> Date
    private let newID: @Sendable () -> UUID
    private let notify: Notifier
    /// Where the developer log's lines go — set by the composition root.
    @ObservationIgnored public var developerLog: DeveloperLogWriter?

    public init(
        library: WatchedFolders,
        scan: ScanWatchedFolderUseCase,
        copy: CopyIntoFolderUseCase,
        now: @escaping @Sendable () -> Date,
        newID: @escaping @Sendable () -> UUID,
        notify: @escaping Notifier
    ) {
        self.library = library
        self.scan = scan
        self.copy = copy
        self.now = now
        self.newID = newID
        self.notify = notify
        // A kept list that can't be read shows as none — and stays as it is: the Domain never writes over it. The
        // window says so.
        do {
            self.list = try library.load()
            self.warnsListIsNotKept = false
        } catch {
            self.list = []
            self.warnsListIsNotKept = true
        }
        self.unreadableFolderCount = library.unreadableCount()
        self.folders = list.map(WatchedFolderRow.init)
    }

    // MARK: - Lifecycle

    /// Called once from `applicationDidFinishLaunching`: resolves every
    /// enabled folder's bookmark, starts its watch, and runs the catch-up scan
    /// that covers files added while the app wasn't running.
    public func start() {
        guard !hasStarted else { return }
        hasStarted = true
        for folder in list where folder.isEnabled {
            activate(folder)
        }
    }

    /// Takes the kept list over again — for settings replaced beneath the running app, by a reset. Without it the next
    /// change would keep the old list whole over the new one. A folder no longer kept, or kept differently, is let go;
    /// one that is new is taken up. A kept list that can't be read leaves this one as it is.
    public func rereadList() {
        guard let kept = try? library.load() else { return }
        warnsListIsNotKept = false
        unreadableFolderCount = library.unreadableCount()
        let new = kept.filter { !list.contains($0) }
        for folder in list where !kept.contains(folder) {
            letGo(of: folder.id)
        }
        list = kept
        guard hasStarted else { return }
        for folder in new where folder.isEnabled {
            activate(folder)
        }
    }

    // MARK: - Folder management (UI entry points)

    /// Registers a folder picked in an open panel. Returns the folder's id for
    /// selection — the existing one when the same path is already listed — or
    /// `nil` when its bookmark couldn't be made, which the window tells
    /// (``addFailure``).
    @discardableResult
    public func addFolder(at url: URL) -> UUID? {
        do {
            let addition = try library.add(url, to: list)
            if addition.added {
                list = addition.folders
                if let folder = list.first(where: { $0.id == addition.id }) {
                    activate(folder)
                }
            }
            return addition.id
        } catch {
            let reason = FailureReason(error)
            addFailure = AddFailure(folderName: ShownName.of(NameForm.composed(url.lastPathComponent)), reason: reason)
            developerLog? { [.couldNotAddWatchedFolder(path: url.path, reason: reason)] }
            return nil
        }
    }

    /// The user has seen the failure.
    public func dismissAddFailure() {
        addFailure = nil
    }

    /// Drops a folder from the list and tears down its runtime. Nothing on
    /// disk is touched — remove, never delete.
    public func removeFolder(_ id: UUID) {
        letGo(of: id)
        list = library.remove(id, from: list)
    }

    /// Ends the folder's watch and access, and forgets what was found in it.
    private func letGo(of id: UUID) {
        stopOpening(id)
        observations[id]?.cancel()
        observations.removeValue(forKey: id)
        endAccess(id)
        resolvedURLs.removeValue(forKey: id)
        latestPlans.removeValue(forKey: id)
        lastPasses.removeValue(forKey: id)
        activity.removeValue(forKey: id)
        brokenFolderIDs.remove(id)
        unfollowedFolderIDs.remove(id)
        volumeForms[id] = nil
        pendingScans[id] = nil
    }

    public func setEnabled(_ enabled: Bool, for id: UUID) {
        guard let updated = library.setEnabled(enabled, for: id, in: list) else { return }
        list = updated
        if enabled {
            if let folder = list.first(where: { $0.id == id }) {
                activate(folder, mayAsk: true)
            }
        } else {
            stopOpening(id)
            observations[id]?.cancel()
            observations.removeValue(forKey: id)
            unfollowedFolderIDs.remove(id)
            endAccess(id)
            resolvedURLs.removeValue(forKey: id)
            // `latestPlans[id]` is kept — the viewer shows the last snapshot
            // with a paused badge instead of going blank.
        }
    }

    public func setRecursesIntoSubfolders(_ recurses: Bool, for id: UUID) {
        guard canChangeSubfolders(id),
              let updated = library.setRecursesIntoSubfolders(recurses, for: id, in: list) else { return }
        list = updated
        requestScan(id, askedFor: false)
    }

    /// Empties one folder's activity feed.
    ///
    /// In-memory only, like the feed itself — there is nothing on disk to
    /// erase, and nothing to undo it with either. That matches the log
    /// window's **Clear Log**, which also just drops what it is holding.
    public func clearActivity(for id: UUID) {
        activity.removeValue(forKey: id)
    }

    public func folder(_ id: UUID) -> WatchedFolderRow? {
        folders.first { $0.id == id }
    }

    public func status(of id: UUID) -> FolderStatus {
        if openings[id] != nil { return .opening }
        if brokenFolderIDs.contains(id) { return .broken }
        guard let folder = list.first(where: { $0.id == id }), folder.isEnabled else { return .paused }
        if unfollowedFolderIDs.contains(id) { return .notFollowed }
        return volumeForms[id].map(FolderStatus.volumeKeepsNames) ?? .watching
    }

    /// What the folder's screen tells of its volume, while the folder is open: why its names are left alone
    /// (``FolderStatus/volumeKeepsNames(_:)``) — `nil` on a volume that keeps names as a Mac's own disk does.
    public func volumeNotice(of id: UUID) -> KeptForm? {
        isOpen(id) ? volumeForms[id] : nil
    }

    /// Whether the folder is open — turned on and reached, composing or not, its changes told or not.
    private func isOpen(_ id: UUID) -> Bool {
        switch status(of: id) {
        case .watching, .volumeKeepsNames, .notFollowed: true
        case .opening, .paused, .broken: false
        }
    }

    public func isScanning(_ id: UUID) -> Bool {
        scanTasks[id] != nil
    }

    /// Whether the folder takes dropped items in — only while it is open (paused and broken folders don't), so what
    /// lands there is composed by the folder's own pass, which a drop asks for itself.
    public func acceptsDrops(into id: UUID) -> Bool {
        isOpen(id)
    }

    /// Whether the folder can be scanned again on request — only while it is open; a paused or broken folder has
    /// nothing to scan with.
    public func canRescan(_ id: UUID) -> Bool {
        isOpen(id)
    }

    /// Whether opening the folder can be tried again on request — a folder that is turned on and couldn't be opened
    /// (its server or disk may be connected by now), or one that is open and has no watch.
    public func canReopen(_ id: UUID) -> Bool {
        let status = status(of: id)
        return (status == .broken || status == .notFollowed) && list.contains { $0.id == id && $0.isEnabled }
    }

    /// Tries again: opens a folder that couldn't be opened; for one that is open and has no watch, asks the system
    /// for the watch again and scans, to take in what changed meanwhile.
    public func reopen(_ id: UUID) {
        guard canReopen(id), let folder = list.first(where: { $0.id == id }) else { return }
        if unfollowedFolderIDs.contains(id), let url = resolvedURLs[id] {
            startObservation(for: id, url: url)
            requestScan(id, askedFor: true)
        } else {
            activate(folder, mayAsk: true)
        }
    }

    /// Whether the folder's subfolder choice can be changed — only while it is being watched; a paused folder keeps
    /// the choice it had until it is turned back on.
    public func canChangeSubfolders(_ id: UUID) -> Bool {
        list.first { $0.id == id }?.isEnabled ?? false
    }

    /// `true` while at least one folder is being watched and what lands in it composed — drives the status dot on the
    /// menu-bar **Watched Folders** item (green vs gray). A folder that is only followed, because of its volume, doesn't
    /// count.
    public var hasLiveWatch: Bool {
        list.contains { status(of: $0.id) == .watching }
    }

    // MARK: - Scanning

    /// The user asks for a pass: everything is tried again, and every failure told again.
    public func rescan(_ id: UUID) {
        requestScan(id, askedFor: true)
    }

    /// Requests a scan, serialized per folder: a request landing mid-scan is
    /// coalesced into one follow-up run after the current one finishes (so
    /// the event burst of our own renames costs at most one extra, silent
    /// rescan).
    private func requestScan(_ id: UUID, askedFor: Bool) {
        pendingScans[id] = askedFor || pendingScans[id] == true
        guard scanTasks[id] == nil else { return }
        scanTasks[id] = Task { [weak self] in
            while let self, let askedFor = self.pendingScans.removeValue(forKey: id) {
                await self.scanOnce(id, askedFor: askedFor)
            }
            self?.scanTasks[id] = nil
        }
    }

    private func scanOnce(_ id: UUID, askedFor: Bool) async {
        guard let folder = list.first(where: { $0.id == id }), folder.isEnabled,
              let url = resolvedURLs[id] else { return }
        let access = accesses[id]
        access?.beginUse()
        defer { access?.endUse() }
        let scan = self.scan
        let recurses = folder.recursesIntoSubfolders
        let previous = lastPasses[id]
        var outcome = await Task.detached(priority: .utility) {
            scan(url, recursesIntoSubfolders: recurses, after: previous, askedFor: askedFor)
        }.value

        // The folder may have been removed while the scan ran off-main.
        guard let current = list.first(where: { $0.id == id }) else { return }
        if current.isEnabled, resolvedURLs[id] != url {
            // Or have moved: what failed then failed because of that, and the pass at its new place tells what is there.
            outcome.failedItems = []
        } else {
            lastPasses[id] = outcome.plan
            latestPlans[id] = ReviewList(outcome.plan).sortedByPath()
            volumeForms[id] = switch outcome.nameKeeping {
            case .asWritten:      nil
            case .composed:       .storedComposed
            case .decomposed:     .storedDecomposed
            case .spellingsApart: .spellingsApart
            case .unsafeToRename: .unsafeToRename
            }
        }

        // Nothing new → a no-op rescan (typically the echo of our own
        // renames). Stays completely silent: no notification, no log,
        // no activity — otherwise every conversion would double-report.
        guard outcome.hasNews else { return }

        recordOutcome(outcome, for: id)
        notify(ConversionResult(outcome.result), WatchedFolderRow(folder).displayName)
    }

    // MARK: - Copy-in (drop onto the viewer window)

    /// Copies dropped items *into* the watched folder (``CopyIntoFolderUseCase``
    /// — names that collide get Finder-style " 2" suffixes). The copy fires the
    /// watch, and the folder's own pass composes the copies moments later.
    public func copyItems(_ urls: [URL], into id: UUID) {
        guard !urls.isEmpty, let folder = list.first(where: { $0.id == id }), folder.isEnabled,
              let destination = resolvedURLs[id] else { return }
        let copy = self.copy
        let folderName = WatchedFolderRow(folder).displayName
        let access = accesses[id]
        access?.beginUse()
        Task {
            defer { access?.endUse() }
            let outcome = await Task.detached(priority: .userInitiated) {
                copy(urls, into: destination)
            }.value
            guard list.contains(where: { $0.id == id }) else { return }

            var kinds: [Activity.Kind] = []
            if outcome.copiedCount > 0 {
                kinds.append(.copied(count: outcome.copiedCount, folderName: folderName))
            }
            if outcome.leftOut > 0 {
                kinds.append(.leftOutOfCopy(count: outcome.leftOut))
            }
            for failure in outcome.failures {
                kinds.append(.copyFailed(name: ShownName.of(failure.name), reason: FailureReason(failure.failure)))
            }
            for kind in kinds { recordActivity(kind, for: id) }
            developerLog? { kinds.map { .activity($0) } }

            // FSEvents will fire on its own, but only after its latency
            // window — this direct rescan makes the drop feel immediate.
            requestScan(id, askedFor: false)
        }
    }

    // MARK: - Private

    /// Opens the folder (bookmark → access → refreshed bookmark or path),
    /// starts the watch, and kicks the initial scan. On failure the folder is
    /// marked broken — shown in the viewer, retried on request (``reopen(_:)``), on next launch or
    /// re-enable.
    ///
    /// The opening itself runs off the main actor: the system may spend a minute
    /// on connecting a server first, and the app — its windows included — would
    /// wait with it. A folder let go or paused meanwhile gives its access back.
    ///
    /// `mayAsk` is for a folder the user just turned on or tried again. Where the app opens one by itself — at
    /// launch, above all — the system connects what it can and puts up no window.
    private func activate(_ folder: WatchedFolder, mayAsk: Bool = false) {
        stopOpening(folder.id)
        let library = self.library
        openings[folder.id] = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<OpenedWatchedFolder, FileFailure> in
                do throws(FileFailure) {
                    return .success(try library.open(folder, mayAsk: mayAsk))
                } catch {
                    return .failure(error)
                }
            }.value
            guard let self, !Task.isCancelled else {
                if case .success(let opened) = result { opened.access.end() }
                return
            }
            self.openings[folder.id] = nil
            self.finishOpening(folder, result)
        }
    }

    private func stopOpening(_ id: UUID) {
        openings[id]?.cancel()
        openings[id] = nil
    }

    private func finishOpening(_ folder: WatchedFolder, _ result: Result<OpenedWatchedFolder, FileFailure>) {
        switch result {
        case .success(let opened):
            accesses[folder.id] = HeldAccess(opened.access)
            resolvedURLs[folder.id] = opened.url
            brokenFolderIDs.remove(folder.id)
            list = library.takeUp(opened, in: list)
            startObservation(for: folder.id, url: opened.url)
            requestScan(folder.id, askedFor: true)
        case .failure(let error):
            markOutOfReach(folder, error)
        }
    }

    /// The folder can't be reached. What was found in it isn't known to be there now, so its rows go: the window
    /// says it can't be reached and offers to try again.
    private func markOutOfReach(_ folder: WatchedFolder, _ error: FileFailure) {
        latestPlans.removeValue(forKey: folder.id)
        lastPasses.removeValue(forKey: folder.id)
        volumeForms[folder.id] = nil
        brokenFolderIDs.insert(folder.id)
        developerLog? { [.watchedFolderUnavailable(path: folder.lastKnownPath, reason: FailureReason(error))] }
    }

    private func startObservation(for id: UUID, url: URL) {
        observations[id]?.cancel()
        let watch = library.watch(url) { [weak self] event in
            // The event arrives on the source's own queue — hop home.
            Task { @MainActor [weak self] in
                self?.handleEvent(event, for: id)
            }
        }
        observations[id] = watch
        // No watch: the folder is open, and nothing tells when it changes. The window says so.
        if watch == nil {
            unfollowedFolderIDs.insert(id)
            developerLog? { [.watchedFolderNotFollowed(path: url.path)] }
        } else {
            unfollowedFolderIDs.remove(id)
        }
    }

    private func handleEvent(_ event: FolderEvent, for id: UUID) {
        switch event {
        case .contentsChanged:
            requestScan(id, askedFor: false)
        case .rootMoved, .rootBack:
            // The folder itself moved — the current watch path is stale — or its volume is connected again.
            // Re-resolving the bookmark tracks the move; failing that, broken.
            // An event can still be on its way when the folder is turned off.
            guard let folder = list.first(where: { $0.id == id }), folder.isEnabled else { return }
            observations[id]?.cancel()
            observations.removeValue(forKey: id)
            endAccess(id)
            resolvedURLs.removeValue(forKey: id)
            activate(folder)
        case .rootGone:
            // The folder's volume was disconnected. Opening the folder again would connect the server or the disk
            // image that was just let go, so it isn't tried here: the folder is out of reach until its volume is
            // back, which the watch — kept for that — tells, or until the user asks.
            guard let folder = list.first(where: { $0.id == id }), folder.isEnabled else { return }
            stopOpening(id)
            endAccess(id)
            resolvedURLs.removeValue(forKey: id)
            markOutOfReach(folder, .volumeGone)
        }
    }

    private func endAccess(_ id: UUID) {
        accesses.removeValue(forKey: id)?.release()
    }

    /// Turns a pass's conversions/failures into activity entries (names only)
    /// and developer-log lines (full paths) — the NFD side spelled out via
    /// ``NameDecomposition``, else both sides of `→` would look identical.
    private func recordOutcome(_ outcome: WatchedFolderScan, for id: UUID) {
        for item in outcome.convertedItems {
            recordActivity(.composed(oldName: ShownName.of(spelledOut(item.decomposedName)),
                                     newName: ShownName.of(item.normalizedName)), for: id)
        }
        for item in outcome.failedItems {
            guard let failure = item.failure else { continue }
            recordActivity(.composeFailed(name: ShownName.of(spelledOut(item.decomposedName)),
                                          reason: FailureReason(failure)), for: id)
        }
        developerLog? {
            let converted = outcome.convertedItems.map { item -> DeveloperLogLine in
                let parent = item.url.deletingLastPathComponent().path
                return .composed(from: parent + "/" + spelledOut(item.decomposedName),
                                 to: parent + "/" + item.normalizedName)
            }
            let failed = outcome.failedItems.compactMap { item -> DeveloperLogLine? in
                guard let failure = item.failure else { return nil }
                let parent = item.url.deletingLastPathComponent().path
                return .composeFailed(path: parent + "/" + spelledOut(item.decomposedName),
                                      reason: FailureReason(failure))
            }
            return converted + failed
        }
    }

    private func spelledOut(_ decomposedName: String) -> String {
        NameDecomposition.of(decomposedName)?.spelledOut ?? decomposedName
    }

    private func recordActivity(_ kind: Activity.Kind, for id: UUID) {
        var entries = activity[id] ?? []
        entries.insert(Activity(id: newID(), date: now(), kind: kind), at: 0)
        if entries.count > Self.activityCap {
            entries.removeLast(entries.count - Self.activityCap)
        }
        activity[id] = entries
    }
}

/// The access an open folder holds: given back once the folder is let go and nothing is at work in it any more — a pass or
/// a copy that lost it halfway would report everything left as a failure.
@MainActor
private final class HeldAccess {
    private let access: FolderAccess
    private var uses = 0
    private var isReleased = false

    init(_ access: FolderAccess) {
        self.access = access
    }

    func beginUse() {
        uses += 1
    }

    func endUse() {
        uses -= 1
        endIfDone()
    }

    func release() {
        isReleased = true
        endIfDone()
    }

    private func endIfDone() {
        if isReleased, uses == 0 { access.end() }
    }
}
