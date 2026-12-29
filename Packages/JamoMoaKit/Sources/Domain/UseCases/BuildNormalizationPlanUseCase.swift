import Foundation

/// Walks the dropped/opened items and produces a read-only ``NormalizationPlan``.
/// No file is touched here — this is the "preview" half of the app.
///
/// Traversal rules:
/// - depth-first, so children are listed before their parent directory;
/// - hidden entries are descended into but never listed or renamed;
/// - `.app` bundles found *inside* a scanned directory are skipped entirely,
///   while an `.app` passed in at the top level is listed (its own name only).
public nonisolated struct BuildNormalizationPlanUseCase: Sendable {
    private let fileSystem: FileSystemGateway
    private let newID: @Sendable () -> UUID

    /// - Parameter newID: each listed item's identity — handed in, like the clock.
    public init(fileSystem: FileSystemGateway, newID: @escaping @Sendable () -> UUID) {
        self.fileSystem = fileSystem
        self.newID = newID
    }

    /// - Parameter recursesIntoFolders: when `false`, a dropped folder is listed
    ///   as a single item (only its own name is normalized) instead of being
    ///   walked into. Controlled by the in-UI quick option.
    public func callAsFunction(
        _ urls: [URL],
        recursesIntoFolders: Bool = true
    ) -> NormalizationPlan {
        self(urls, recursesIntoFolders: recursesIntoFolders, keepingIdentitiesOf: [])
    }

    /// The same walk over a place listed before: an entry at the path of one of `previous`'s items keeps that item's
    /// identity — the same file read again is the same item — and only what is new gets a new one. Paths match the
    /// way the file system matches names, composed and decomposed forms alike, so a file the last pass composed is
    /// still that file; each identity goes to one entry at most — where a folder holds a name in both forms, to the
    /// one spelled as before. Nothing else is carried over: what the item is, and how its volume keeps names, is read
    /// again.
    func callAsFunction(
        _ urls: [URL],
        recursesIntoFolders: Bool,
        keepingIdentitiesOf previous: [NormalizationItem]
    ) -> NormalizationPlan {
        var known = Dictionary(grouping: previous.map { Known(path: $0.url.path, id: $0.id) }, by: \.path)
        var items: [NormalizationItem] = []
        var failures: [ScanFailure] = []
        for url in urls {
            do {
                let entry = try fileSystem.rawEntry(at: url)
                append(entry, at: url, recursesIntoFolders: recursesIntoFolders,
                       into: &items, failures: &failures, known: &known)
            } catch {
                // Don't silently drop the item — an unreadable drop looks
                // identical to "nothing to fix" otherwise.
                failures.append(ScanFailure(path: url.path, failure: error))
            }
        }
        return NormalizationPlan(items: items, scanFailures: failures)
    }

    private func append(
        _ entry: RawEntry,
        at url: URL,
        recursesIntoFolders: Bool,
        into items: inout [NormalizationItem],
        failures: inout [ScanFailure],
        known: inout [String: [Known]]
    ) {
        // Recurse into non-bundle directories first, so children land before the
        // parent in the list (and therefore get renamed first when applied).
        if recursesIntoFolders, entry.isDirectory, !entry.isAppBundle {
            do {
                let children = try fileSystem.rawEntries(inDirectory: url)
                for child in children where !child.isAppBundle {
                    append(child,
                           at: url.entry(named: child.rawName, isDirectory: child.isDirectory),
                           recursesIntoFolders: recursesIntoFolders,
                           into: &items,
                           failures: &failures,
                           known: &known)
                }
            } catch {
                // The directory itself is still listed below (its own name is
                // normalizable); only its *contents* are unknown — record that
                // instead of presenting it as empty.
                failures.append(ScanFailure(path: url.path, failure: error))
            }
        }

        // Hidden entries are descended into (above) but never listed or renamed.
        guard !entry.isHidden else { return }

        let before = Self.take(url.path, from: &known)
        items.append(
            NormalizationItem(id: before?.id ?? newID(),
                              url: url,
                              rawName: entry.rawName,
                              isDirectory: entry.isDirectory,
                              nameKeeping: entry.nameKeeping)
        )
    }

    /// Takes what was known of the item at `path` — of the one spelled the same, if two were known there.
    private static func take(_ path: String, from known: inout [String: [Known]]) -> Known? {
        guard let there = known[path], !there.isEmpty else { return nil }
        let index = there.firstIndex { $0.path.unicodeScalars.elementsEqual(path.unicodeScalars) } ?? 0
        return known[path]?.remove(at: index)
    }

    /// What an earlier pass knew of the item at a path.
    private struct Known {
        let path: String
        let id: UUID
    }
}
