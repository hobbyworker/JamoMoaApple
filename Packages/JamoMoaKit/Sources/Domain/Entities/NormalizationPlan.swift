import Foundation

/// A top-level item or directory listing that couldn't be read during the
/// preview walk (EACCES, I/O error, vanished file…). Carried on the plan so
/// the UI can say "couldn't read N items" instead of silently presenting an
/// incomplete list as if it were complete.
public nonisolated struct ScanFailure: Sendable, Equatable, Identifiable {
    /// The unreadable path — also the identity, so re-scanning the same path
    /// naturally dedupes.
    public let path: String
    /// Why it couldn't be read.
    public let failure: FileFailure

    public var id: String { path }

    init(path: String, failure: FileFailure) {
        self.path = path
        self.failure = failure
    }
}

/// An ordered list of items to normalize.
///
/// Order is depth-first — every child appears before the directory that contains
/// it — so applying the plan top-to-bottom renames leaves before their parents,
/// which keeps each parent's path valid until its turn comes.
public nonisolated struct NormalizationPlan: Sendable, Equatable {
    public var items: [NormalizationItem]
    /// Items the preview walk failed to read. Not in `items` — there's nothing
    /// actionable per entry — but surfaced as a warning banner in the UI.
    public var scanFailures: [ScanFailure] = []

    public init(items: [NormalizationItem], scanFailures: [ScanFailure] = []) {
        self.items = items
        self.scanFailures = scanFailures
    }

    public var isEmpty: Bool { items.isEmpty }

    /// Items currently in NFD form — eligible to be **composed**.
    public var composableCount: Int {
        items.lazy.filter(NormalizationDirection.compose.accepts).count
    }

    /// Items currently in NFC form (with composable content) — eligible to be
    /// **decomposed**.
    public var decomposableCount: Int {
        items.lazy.filter(NormalizationDirection.decompose.accepts).count
    }

    public var failedCount: Int {
        items.lazy.filter { $0.failure != nil }.count
    }

    // `contains` short-circuits on the first hit — these run per render, so
    // don't pay a full count just to answer a yes/no.
    public var hasComposable: Bool { items.contains(where: NormalizationDirection.compose.accepts) }
    public var hasDecomposable: Bool { items.contains(where: NormalizationDirection.decompose.accepts) }

    /// This list with `built` — a fresh walk of `roots` — merged in. Items
    /// already listed stay as they are, so dropping the same things again
    /// doesn't list them twice; new ones join at the end. Walking a root again
    /// retries what couldn't be read under it, so an earlier failure at or under
    /// one of `roots` gives way to the new walk's own, deduped by path.
    public func merging(_ built: NormalizationPlan, walkedRoots roots: [URL]) -> NormalizationPlan {
        let known = Places(items.lazy.map(\.url.path))
        let merged = items + built.items.filter { !known.contains($0.url.path, asOn: $0.nameKeeping) }

        let rootPaths = roots.map(\.path)
        var failures = scanFailures.filter { failure in !rootPaths.contains(where: failure.path.isPath(atOrIn:)) }
        let knownFailurePaths = Set(failures.map(\.path))
        failures += built.scanFailures.filter { !knownFailurePaths.contains($0.path) }

        return NormalizationPlan(items: merged, scanFailures: failures)
    }

    /// The ids among `ids` that `direction` can convert, in plan order — children
    /// before their parents, the order a run renames in.
    public func eligibleIDs(
        among ids: Set<NormalizationItem.ID>,
        for direction: NormalizationDirection
    ) -> [NormalizationItem.ID] {
        items.filter { ids.contains($0.id) && direction.accepts($0) }.map(\.id)
    }

    /// The items among `ids` that aren't inside another of them — what to take when a folder is taken whole, so nothing
    /// in it is taken twice.
    public func outermostItems(among ids: Set<NormalizationItem.ID>) -> [NormalizationItem] {
        let chosen = items.filter { ids.contains($0.id) }
        let folders = Places(chosen.lazy.filter(\.isDirectory).map(\.url.path))
        return chosen.filter { item in
            var folder = item.url.path.folderAndName.folder
            while !folder.isEmpty {
                if folders.contains(folder, asOn: item.nameKeeping) { return false }
                folder = folder.folderAndName.folder
            }
            return true
        }
    }

    /// Places on disk, found by path the way the volume asked finds a name: under either spelling, except where the
    /// two spellings of a name are two names (``NameKeeping/spellingsApart``) — there the other spelling is another
    /// place.
    private struct Places {
        private let spellings: [String: [String]]

        init(_ paths: some Sequence<String>) {
            // `String` keys fold the two spellings into one.
            spellings = Dictionary(grouping: paths, by: { $0 })
        }

        func contains(_ path: String, asOn nameKeeping: NameKeeping) -> Bool {
            guard let there = spellings[path] else { return false }
            return nameKeeping != .spellingsApart
                || there.contains { $0.unicodeScalars.elementsEqual(path.unicodeScalars) }
        }
    }
}
