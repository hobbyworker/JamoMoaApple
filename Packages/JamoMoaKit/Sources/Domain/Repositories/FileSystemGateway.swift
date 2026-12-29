import Foundation

/// Abstracts the filesystem operations the domain layer needs.
///
/// Everything name-related is expressed in terms of *raw* on-disk bytes, because
/// `URL`/`FileManager` decompose paths to NFD and would otherwise make it
/// impossible for the domain to tell an already-fixed name from a broken one.
public nonisolated protocol FileSystemGateway: Sendable {
    /// The on-disk entry for one item the app has direct access to (a dropped or
    /// opened file/folder).
    func rawEntry(at url: URL) throws(FileFailure) -> RawEntry

    /// Immediate children of a directory, with raw on-disk names. Includes hidden
    /// entries (e.g. `.DS_Store`).
    func rawEntries(inDirectory url: URL) throws(FileFailure) -> [RawEntry]

    /// Renames the entry named exactly `currentName` in `folder` to `newName`,
    /// keeping it there. Both names are `String`s on purpose: each carries the
    /// exact scalars — on disk now, and to write — which a `URL` cannot. A
    /// `URL`'s path decomposes the names in it, and a rename from the decomposed
    /// spelling to the decomposed spelling is, to the kernel, no rename at all:
    /// it succeeds and leaves the name as it was.
    func rename(_ currentName: String, in folder: URL, to newName: String) throws(FileFailure)

    /// Whether the two places hold one item — the same file or folder, by whatever way it is reached. `false` when
    /// there is nothing at one of them.
    func isSameItem(_ one: URL, _ other: URL) -> Bool

    /// Whether `place` is `folder` itself or lies in it, however deep and by whatever way it is reached.
    func isInside(_ place: URL, folder: URL) -> Bool

    /// Lets the renames under way end, and no other begin — for an app about to quit: a rename is more than one step
    /// where a file came from elsewhere, and one cut short would leave it without the mark that has it checked.
    func endRenames()
}
