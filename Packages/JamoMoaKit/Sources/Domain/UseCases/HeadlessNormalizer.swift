import Foundation

/// What a headless run did, in counts — the whole result a no-UI caller
/// (Finder service, Shortcuts intent) can report back.
public nonisolated struct HeadlessNormalizationResult: Sendable, Equatable {
    /// Eligible items successfully renamed.
    public let convertedCount: Int
    /// Renames attempted and failed (kept their form; retryable in the UI).
    public let failedCount: Int
    /// Entries the preview walk couldn't read (EACCES folder, vanished file).
    public let scanFailureCount: Int
    /// Items with nothing to do — neutral, or already in the target form.
    public let untouchedCount: Int
    /// Items in the form the run was to change that stay as they are because of their volume — composing them would
    /// take them out of the system's reach, their volume can't store the name that way, or the rename might cost the
    /// file (``NormalizationDirection/acceptsUnreviewed(_:)``). The review window says which, and what can be done.
    public let heldBackCount: Int

    init(convertedCount: Int, failedCount: Int, scanFailureCount: Int, untouchedCount: Int, heldBackCount: Int = 0) {
        self.convertedCount = convertedCount
        self.failedCount = failedCount
        self.scanFailureCount = scanFailureCount
        self.untouchedCount = untouchedCount
        self.heldBackCount = heldBackCount
    }
}

/// One-shot, no-UI version of the drop → convert flow, for entry points that
/// have no review step: the immediate Finder services and the Shortcuts file
/// intents. Composes the same two use cases the UI runs, so behavior (depth
/// -first order, rebasing, failure semantics) is identical to pressing
/// "Compose All" on a fresh drop.
///
/// Synchronous and IO-bound — callers hop off the main actor.
public nonisolated struct HeadlessNormalizer: Sendable {
    private let buildPlan: BuildNormalizationPlanUseCase
    private let normalizePlan: NormalizePlanUseCase
    private let access: ScopedAccess

    /// - Parameter newID: each listed item's identity — handed in, like the clock.
    public init(fileSystem: FileSystemGateway, access: ScopedAccess, newID: @escaping @Sendable () -> UUID) {
        self.buildPlan = BuildNormalizationPlanUseCase(fileSystem: fileSystem, newID: newID)
        self.normalizePlan = NormalizePlanUseCase(fileSystem: fileSystem)
        self.access = access
    }

    /// ``run(_:direction:recursesIntoFolders:)`` on files another app handed over (a Shortcuts run): each one's sandbox
    /// access is held for the whole walk and rename. Some deliveries need it; for the rest it grants nothing and costs
    /// nothing.
    public func runHoldingAccess(
        _ urls: [URL],
        direction: NormalizationDirection,
        recursesIntoFolders: Bool
    ) -> HeadlessNormalizationResult {
        let tokens = urls.map(access.begin)
        defer { tokens.forEach { $0.end() } }
        return run(urls, direction: direction, recursesIntoFolders: recursesIntoFolders)
    }

    /// Converts what it is given; `recursesIntoFolders` says whether a folder's contents go too — the caller's
    /// choice, never a default.
    public func run(
        _ urls: [URL],
        direction: NormalizationDirection,
        recursesIntoFolders: Bool
    ) -> HeadlessNormalizationResult {
        let plan = buildPlan(urls, recursesIntoFolders: recursesIntoFolders)
        // Nobody reviews this run, so it takes what such a run may (`acceptsUnreviewed`) and says how many it left
        // for the review window.
        let concerned = plan.items.lazy.filter(direction.concerns).count
        let eligible = Set(plan.items.filter(direction.acceptsUnreviewed).map(\.id))
        let result = normalizePlan(plan, itemIDs: plan.items.map(\.id).filter(eligible.contains), direction: direction)
        // A fresh plan carries no failure, so every one counted here came from this run's renames.
        let failed = result.failedCount
        // Less what still reads as it did: the run renamed it, and its volume didn't keep the name.
        let converted = result.items.lazy.filter { eligible.contains($0.id) && !direction.concerns($0) }.count
        return HeadlessNormalizationResult(
            convertedCount: converted,
            failedCount: failed,
            scanFailureCount: result.scanFailures.count,
            untouchedCount: plan.items.count - concerned,
            heldBackCount: concerned - converted - failed
        )
    }
}
