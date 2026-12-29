import Foundation

/// Where the watched-folder list is kept between launches.
public nonisolated protocol WatchedFolderStore: Sendable {
    /// The list as last saved — empty when nothing was ever saved. What was saved but can't be read is a failure, not
    /// an empty list: the list is saved whole, so an empty one would be written over it.
    func load() throws(StoreFailure) -> [WatchedFolder]
    /// How many folders of a list that could be read couldn't be read themselves. They aren't among ``load()``'s, and
    /// ``save(_:)`` keeps them as they were written, after the folders it is given.
    func unreadableCount() -> Int
    /// Keeps `folders` in place of the list kept so far.
    func save(_ folders: [WatchedFolder])
}
