import Foundation

/// Which way to convert a name.
public nonisolated enum NormalizationDirection: Sendable {
    /// NFD → NFC (the app's primary fix). Eligible: ``NormalizationItem/State/decomposed`` — except on a volume that
    /// stores every name decomposed (``NameKeeping/decomposed``), where nothing can compose one, and on one where
    /// the rename might cost the file (``NameKeeping/unsafeToRename``).
    case compose
    /// NFC → NFD. Eligible: ``NormalizationItem/State/composed`` — only on a volume that stores a name as written
    /// (``NameKeeping/asWritten``, ``NameKeeping/spellingsApart``); on the others no name can be handed over
    /// decomposed and kept that way, or the rename might cost the file.
    case decompose

    /// Whether `item` can go this way — the one eligibility rule every run a person starts uses.
    public func accepts(_ item: NormalizationItem) -> Bool {
        switch self {
        case .compose:
            item.state == .decomposed && item.nameKeeping != .decomposed && item.nameKeeping != .unsafeToRename
        case .decompose:
            item.state == .composed && (item.nameKeeping == .asWritten || item.nameKeeping == .spellingsApart)
        }
    }

    /// Whether `item` goes this way in a run nobody reviews first — a watched folder's pass, a Finder service, a
    /// Shortcuts action. The same rule, less one case: a name isn't composed where that takes the item out of the
    /// system's reach (``NameKeeping/spellingsApart``). That is a person's call, made where the price is shown.
    public func acceptsUnreviewed(_ item: NormalizationItem) -> Bool {
        accepts(item) && !(self == .compose && item.nameKeeping == .spellingsApart)
    }

    /// Whether `item` has the form this direction changes, whatever its volume allows.
    public func concerns(_ item: NormalizationItem) -> Bool {
        item.state == (self == .compose ? .decomposed : .composed)
    }

    /// `text` in this direction's form (``NameForm``): composed, or decomposed.
    public func apply(to text: String) -> String {
        switch self {
        case .compose:   NameForm.composed(text)
        case .decompose: NameForm.decomposed(text)
        }
    }
}

/// Executes a ``NormalizationPlan`` in either direction — composing decomposed
/// names to NFC, or decomposing composed names back to NFD — over the whole list
/// or a single item, reporting the outcome back as an updated plan.
///
/// The two directions undo each other: a decomposed name composed and then
/// decomposed is the name it was, scalar for scalar, because ``NameForm`` leaves
/// alone the characters the standard forms would replace for good. That's why
/// "decompose" fully subsumes the old "revert" — it works on *any* composed
/// file, not just one this app just composed.
///
/// Item `id`s are preserved, so the UI can diff old and new plans and animate
/// each row's state change. Renaming a directory moves everything beneath it, so
/// a run follows the folders it renames (``MovedFolders``) and ends by putting
/// every nested item's URL on its new path — that is what lets the user convert
/// items individually, in any order, without leaving the rest of the plan
/// pointing at stale paths.
///
/// **A rename where the two spellings are two names is read back.** What
/// keeps the names of such a volume (``NameKeeping/spellingsApart``) is
/// something behind it — a server, another maker's driver — so the run lists
/// each folder it renamed in once more. A name that still reads as it did was
/// not stored as written: the item shows the name as it reads, and nothing
/// more is offered for it (``NameKeeping/unsafeToRename``). A folder that can't
/// be listed — under the sandbox a file handed over alone comes without its
/// folder — tells nothing, and the volume's word stands.
///
/// **A name its folder holds twice isn't converted.** A volume that stores
/// names composed (``NameKeeping/composed``) may hold a name in both forms, one
/// of them stored by another system. A listing shows both and gives them one
/// name, and whichever is asked for, the volume hands over the same one: a
/// rename would say nothing of the other. Each folder is listed once before a
/// run, and both items are told their name is taken.
public nonisolated struct NormalizePlanUseCase: Sendable {
    private let fileSystem: FileSystemGateway

    public init(fileSystem: FileSystemGateway) {
        self.fileSystem = fileSystem
    }

    /// Converts every eligible item, in plan order (children before parents).
    /// `onProgress` is called with the running count of items attempted —
    /// throttled (every 64) so a large run doesn't flood the caller; the caller
    /// still gets the final plan when this returns.
    public func callAsFunction(
        _ plan: NormalizationPlan,
        direction: NormalizationDirection,
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) -> NormalizationPlan {
        run(plan, over: plan.items.indices.filter { direction.accepts(plan.items[$0]) }, direction: direction,
            onProgress: onProgress)
    }

    /// Converts the given items one by one, in the order given — a selection,
    /// with ``NormalizationPlan/eligibleIDs(among:for:)`` supplying the ids in
    /// plan order. A directory renamed earlier has already moved what is in it. An
    /// id that isn't eligible for `direction` (wrong form, neutral, or not
    /// found) is passed over. `onProgress` is throttled the same way as the
    /// whole-plan run.
    public func callAsFunction(
        _ plan: NormalizationPlan,
        itemIDs: [NormalizationItem.ID],
        direction: NormalizationDirection,
        onProgress: (@Sendable (Int) -> Void)? = nil
    ) -> NormalizationPlan {
        let places = Dictionary(zip(plan.items.map(\.id), plan.items.indices), uniquingKeysWith: { first, _ in first })
        return run(plan, over: itemIDs.map { places[$0] }, direction: direction, onProgress: onProgress)
    }

    // MARK: - Private

    /// Converts the items at `indices`, in that order, passing over what isn't there or can't go this way.
    private func run(
        _ plan: NormalizationPlan,
        over indices: [Int?],
        direction: NormalizationDirection,
        onProgress: (@Sendable (Int) -> Void)?
    ) -> NormalizationPlan {
        var result = plan
        var moved = MovedFolders()
        var done = 0
        var renamed: [Int] = []
        let heldTwice = itemsHeldTwice(among: indices.compactMap { $0.map { plan.items[$0] } }.filter(direction.accepts))
        for index in indices {
            if let index, direction.accepts(result.items[index]),
               convert(at: index, direction: direction, heldTwice: heldTwice, moved: &moved, in: &result) {
                renamed.append(index)
            }
            done += 1
            if done & 0x3F == 0 { onProgress?(done) }
        }
        renamed += convertWhereTheWayGotShorter(among: indices, direction: direction, heldTwice: heldTwice,
                                                moved: &moved, in: &result)
        // Final tick: without it a run smaller than the throttle window never
        // reports at all (the counter UI would sit at 0/N for a 2–63 item
        // batch) and larger runs never reach their last partial window.
        if done & 0x3F != 0 { onProgress?(done) }
        moved.settle(&result)
        // Once for the run, not once an item: a folder is listed again a single time however many of its names
        // were renamed.
        readBack(renamed, in: &result)
        return result
    }

    /// Converts once more what a download's mark kept from it (``FileFailure/Cause/losesDownloadMark``), when folders were
    /// composed after it was tried: the system may not reach a mark at the end of a very long way, and a composed name is
    /// a third as long. Again for as long as another folder follows, a deeper one each time. Returns what was renamed.
    private func convertWhereTheWayGotShorter(
        among indices: [Int?],
        direction: NormalizationDirection,
        heldTwice: Set<NormalizationItem.ID>,
        moved: inout MovedFolders,
        in plan: inout NormalizationPlan
    ) -> [Int] {
        guard direction == .compose else { return [] }
        var kept = indices.compactMap { $0 }.filter { plan.items[$0].failure?.cause == .losesDownloadMark }
        var renamed: [Int] = []
        var folderCount = 0
        while !kept.isEmpty, moved.count > folderCount {
            folderCount = moved.count
            for index in kept where convert(at: index, direction: direction, heldTwice: heldTwice, moved: &moved, in: &plan) {
                renamed.append(index)
            }
            kept.removeAll { plan.items[$0].failure?.cause != .losesDownloadMark }
        }
        return renamed
    }

    /// The items whose name their folder holds twice, in one form and the other — on a volume that stores names
    /// composed, where the two read as one name. A folder that can't be listed — under the sandbox a file handed over
    /// alone comes without its folder — tells nothing, and its items are converted as any other.
    private func itemsHeldTwice(among items: [NormalizationItem]) -> Set<NormalizationItem.ID> {
        // Folders by path as `String`: on such a volume the two spellings of a folder's name find one folder.
        let byFolder = Dictionary(grouping: items.lazy.filter { $0.nameKeeping == .composed },
                                  by: { $0.url.deletingLastPathComponent().path })
        var heldTwice: Set<NormalizationItem.ID> = []
        for items in byFolder.values {
            guard let listed = try? fileSystem.rawEntries(inDirectory: items[0].url.deletingLastPathComponent())
            else { continue }
            let holdings = Dictionary(listed.map { ($0.rawName, 1) }, uniquingKeysWith: +)
            heldTwice.formUnion(items.lazy.filter { holdings[$0.rawName, default: 0] > 1 }.map(\.id))
        }
        return heldTwice
    }

    /// Renames one item — unless its folder holds its name twice (`heldTwice`) — and says whether the rename went
    /// through; a failure is recorded on the item. Its URL keeps the folder it had before the run (``MovedFolders``).
    private func convert(
        at index: Int,
        direction: NormalizationDirection,
        heldTwice: Set<NormalizationItem.ID>,
        moved: inout MovedFolders,
        in plan: inout NormalizationPlan
    ) -> Bool {
        let item = plan.items[index]
        guard !heldTwice.contains(item.id) else {
            plan.items[index].failure = .nameHeldTwice
            return false
        }
        let targetName: String
        let newState: NormalizationItem.State
        switch direction {
        case .compose:
            targetName = item.normalizedName
            newState = .composed
        case .decompose:
            targetName = item.decomposedName
            newState = .decomposed
        }

        let path = item.url.path
        let folder = path.folderAndName.folder
        do {
            // From the name exactly as it is on disk, never the URL's leaf —
            // that one may already be decomposed, and decomposed to decomposed
            // renames nothing.
            try fileSystem.rename(item.rawName, in: URL(exactPath: moved.now(folder) + "/", isDirectory: true),
                                  to: targetName)
            plan.items[index].url = URL(exactPath: folder + "/" + targetName, isDirectory: item.isDirectory)
            plan.items[index].rawName = targetName
            plan.items[index].state = newState
            plan.items[index].failure = nil
            // Only a *directory* rename moves other items.
            if item.isDirectory {
                moved.record(path, renamedTo: targetName, spellingsApart: item.nameKeeping == .spellingsApart)
            }
            return true
        } catch {
            // A failed rename leaves the file (and so its form) untouched — only
            // record why; `state` stays as-is so the row still offers the same
            // action for a retry.
            plan.items[index].failure = error
            return false
        }
    }

    /// Reads back the names this run wrote on a volume that keeps the two spellings of a name apart
    /// (``NameKeeping/spellingsApart``) — after the whole run, when every item is where its folders' renames left it,
    /// and each folder once. An item whose name reads in another form than it was written in shows the name as it
    /// reads, and is offered nothing more (``NameKeeping/unsafeToRename``).
    private func readBack(_ renamed: [Int], in plan: inout NormalizationPlan) {
        // Folders by their exact path: `String` keys would take two folders whose names differ only in form for one.
        var writtenByFolder: [[UInt8]: (folder: URL, items: [Int])] = [:]
        for index in renamed where plan.items[index].nameKeeping == .spellingsApart {
            let folder = plan.items[index].url.deletingLastPathComponent()
            writtenByFolder[Array(folder.path.utf8), default: (folder, [])].items.append(index)
        }

        for (folder, items) in writtenByFolder.values {
            guard let listed = try? fileSystem.rawEntries(inDirectory: folder) else { continue }
            // The names as they read, scalar for scalar — and, under `String` keys, by the name whichever its form.
            let exactNames = Set(listed.map { Array($0.rawName.unicodeScalars) })
            let namesRead = Dictionary(listed.map { ($0.rawName, $0.rawName) }, uniquingKeysWith: { first, _ in first })
            for index in items {
                let item = plan.items[index]
                // Under neither form it is gone from the folder altogether: somebody else's doing, and nothing to say
                // of the volume.
                guard !exactNames.contains(Array(item.rawName.unicodeScalars)), let read = namesRead[item.rawName]
                else { continue }
                plan.items[index].rawName = read
                plan.items[index].state =
                    read.unicodeScalars.elementsEqual(item.normalizedName.unicodeScalars) ? .composed : .decomposed
                plan.items[index].nameKeeping = .unsafeToRename
            }
        }
    }
}

/// Where the folders a run has renamed are now. While the run goes on, every item's URL keeps the folder it had before the
/// run — so a folder is known by one path throughout, whatever is renamed above it — and only a rename asks where that
/// is now. The items follow together once the run is over (``settle(_:)``): moving each one with every folder would
/// take the number of folders times the number of items.
private nonisolated struct MovedFolders {
    private struct Move {
        let path: String
        let newName: String
        /// The volume keeps the two spellings of a name apart: the other spelling of `path` is another folder.
        let isExact: Bool
    }

    /// By the path before the run. `String` keys take the two spellings of a path for one: an item the system handed
    /// over comes with the system's spelling of the way to it, which may not be the folder's own.
    private var moves: [String: Move] = [:]
    /// What ``now(_:)`` has worked out since the last move.
    private var worked: [String: (path: String, now: String)] = [:]

    /// How many folders were renamed.
    var count: Int { moves.count }

    mutating func record(_ path: String, renamedTo newName: String, spellingsApart: Bool) {
        moves[path] = Move(path: path, newName: newName, isExact: spellingsApart)
        worked.removeAll(keepingCapacity: true)
    }

    /// The path the folder that was at `path` has now.
    mutating func now(_ path: String) -> String {
        guard !moves.isEmpty, !path.isEmpty else { return path }
        if let known = worked[path], known.path.utf8.elementsEqual(path.utf8) { return known.now }
        let (folder, name) = path.folderAndName
        var newName = name
        if let move = moves[path], !move.isExact || move.path.utf8.elementsEqual(path.utf8) { newName = move.newName }
        let now = now(folder) + "/" + newName
        worked[path] = (path, now)
        return now
    }

    /// Puts every item where its folders' renames have taken it.
    mutating func settle(_ plan: inout NormalizationPlan) {
        guard !moves.isEmpty else { return }
        for index in plan.items.indices {
            let item = plan.items[index]
            let (folder, name) = item.url.path.folderAndName
            let now = now(folder)
            guard !now.utf8.elementsEqual(folder.utf8) else { continue }
            plan.items[index].url = URL(exactPath: now + "/" + name, isDirectory: item.isDirectory)
        }
    }
}
