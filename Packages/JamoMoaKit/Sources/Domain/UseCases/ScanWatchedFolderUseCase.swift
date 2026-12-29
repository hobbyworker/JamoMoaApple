import Foundation

/// One pass over a watched folder: list its children through the raw-byte gateway, build a plan from them, and
/// compose everything eligible. The folder itself is never an item — its bookmark anchors the feature, and renaming a
/// folder the user explicitly picked is overreach:
/// - recursion *on* walks each child fully;
/// - recursion *off* still converts the direct children's own names, just without descending
///   (``BuildNormalizationPlanUseCase``'s non-recursive mode).
/// An unreadable folder comes back as a plan holding only that failure. A file the last pass listed keeps its
/// identity — the same file read again is the same item.
///
/// **A pass only composes a name that then reads composed.** On a volume that decides the form of a name itself
/// (``RawEntry/nameKeeping``) every name reads decomposed whatever is stored, so a pass would compose the same names
/// again each time — and each rename is an event that starts the next pass. Such names are left alone.
///
/// **Nor one that the system would then lose, or the volume.** Where the two spellings of a name are two names
/// (``NameKeeping/spellingsApart``), a composed name is out of the system's reach; where a rename might cost the file
/// (``NameKeeping/unsafeToRename``), nothing renames it. A pass nobody reviews leaves both alone.
///
/// **A failure is told once.** A locked file fails in every pass, and every change in the folder makes one: the same
/// failure as last time is no news. It is tried again all the same — it may be unlocked by now — but for a rename that
/// was made and taken back (``FileFailure/Cause/losesDownloadMark``): that one is a change in the folder itself, and
/// would make the next pass, and that the next, without end. A pass the user asked for tries and tells everything.
///
/// Synchronous and IO-bound — callers hop off the main actor.
public nonisolated struct ScanWatchedFolderUseCase: Sendable {
    private let fileSystem: FileSystemGateway
    private let newID: @Sendable () -> UUID

    /// - Parameter newID: each listed item's identity — handed in, like the clock.
    public init(fileSystem: FileSystemGateway, newID: @escaping @Sendable () -> UUID) {
        self.fileSystem = fileSystem
        self.newID = newID
    }

    /// - Parameters:
    ///   - previous: the folder's last pass, whose items' identities the same files keep — `nil` for the first.
    ///   - askedFor: the user asked for this pass; a change in the folder makes the others.
    public func callAsFunction(_ folderURL: URL, recursesIntoSubfolders: Bool,
                               after previous: NormalizationPlan?, askedFor: Bool) -> WatchedFolderScan {
        let children: [RawEntry]
        do {
            children = try fileSystem.rawEntries(inDirectory: folderURL)
        } catch {
            let failure = ScanFailure(path: folderURL.path, failure: error)
            return WatchedFolderScan(plan: NormalizationPlan(items: [], scanFailures: [failure]),
                                     attemptedCount: 0, convertedItems: [], failedItems: [],
                                     nameKeeping: .asWritten)
        }

        let childURLs = children.map { folderURL.entry(named: $0.rawName, isDirectory: $0.isDirectory) }
        let buildPlan = BuildNormalizationPlanUseCase(fileSystem: fileSystem, newID: newID)
        var plan = buildPlan(childURLs, recursesIntoFolders: recursesIntoSubfolders,
                             keepingIdentitiesOf: previous?.items ?? [])
        // The folder's own volume — where its children's names are kept — whether or not it holds anything yet.
        let keeping = children.first { $0.nameKeeping != .asWritten }?.nameKeeping
            ?? (try? fileSystem.rawEntry(at: folderURL))?.nameKeeping ?? .asWritten

        let failures = askedFor ? [:] : Dictionary(
            (previous?.items ?? []).compactMap { item in item.failure.map { (item.id, $0) } },
            uniquingKeysWith: { first, _ in first })

        // Plan order — children before their parents, the order a run renames in. Only where a composed name then
        // reads composed.
        var attempted: [NormalizationItem.ID] = []
        for index in plan.items.indices
        where plan.items[index].state == .decomposed && plan.items[index].nameKeeping == .asWritten {
            if let failure = failures[plan.items[index].id], failure.cause == .losesDownloadMark {
                plan.items[index].failure = failure
            } else {
                attempted.append(plan.items[index].id)
            }
        }
        guard !attempted.isEmpty else {
            return WatchedFolderScan(plan: plan, attemptedCount: 0, convertedItems: [], failedItems: [],
                                     nameKeeping: keeping)
        }

        let normalizePlan = NormalizePlanUseCase(fileSystem: fileSystem)
        let result = normalizePlan(plan, itemIDs: attempted, direction: .compose)
        let attemptedIDs = Set(attempted)
        var converted: [NormalizationItem] = []
        var failed: [NormalizationItem] = []
        for item in result.items where attemptedIDs.contains(item.id) {
            if item.state == .composed {
                converted.append(item)
            } else if let failure = item.failure, failure != failures[item.id] {
                failed.append(item)
            }
        }
        // The folder itself went somewhere else meanwhile: what failed, failed because of that.
        if !failed.isEmpty, (try? fileSystem.rawEntry(at: folderURL)) == nil { failed = [] }
        return WatchedFolderScan(plan: result, attemptedCount: attemptedIDs.count,
                                 convertedItems: converted, failedItems: failed, nameKeeping: keeping)
    }
}

/// What one pass over a watched folder found and did.
public nonisolated struct WatchedFolderScan: Sendable {
    /// The folder's contents after the pass — composed items now composed.
    public var plan: NormalizationPlan
    /// How many items the pass set out to compose (0 = nothing to do — typically the echo of our own renames). A name
    /// whose volume decides its form isn't among them.
    public var attemptedCount: Int
    public var convertedItems: [NormalizationItem]
    /// The items that failed for a reason they didn't fail for in the last pass. The rest that failed are in ``plan``,
    /// with their failure.
    public var failedItems: [NormalizationItem]
    /// How the folder's volume keeps names. Anything but ``NameKeeping/asWritten`` means the pass leaves names here
    /// alone.
    public var nameKeeping: NameKeeping

    init(plan: NormalizationPlan, attemptedCount: Int,
         convertedItems: [NormalizationItem], failedItems: [NormalizationItem], nameKeeping: NameKeeping) {
        self.plan = plan
        self.attemptedCount = attemptedCount
        self.convertedItems = convertedItems
        self.failedItems = failedItems
        self.nameKeeping = nameKeeping
    }

    /// Whether the pass has anything to tell: a name it composed, or a new failure.
    public var hasNews: Bool { !convertedItems.isEmpty || !failedItems.isEmpty }

    /// The pass in counts — the same shape a run without a review step reports.
    public var result: HeadlessNormalizationResult {
        HeadlessNormalizationResult(
            convertedCount: convertedItems.count,
            failedCount: failedItems.count,
            scanFailureCount: plan.scanFailures.count,
            untouchedCount: plan.items.count - attemptedCount
        )
    }
}
