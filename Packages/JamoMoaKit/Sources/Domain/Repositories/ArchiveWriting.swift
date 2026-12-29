import Foundation

/// Writes an archive of files and folders.
public nonisolated protocol ArchiveWriting: Sendable {
    /// The filename extension its archives take, without the dot.
    var fileExtension: String { get }

    /// Writes `entries` as one archive at `url`, replacing what was there — whole or not at all: on a failure, what was
    /// at `url` stays as it was. The names inside are the entries' paths, marked as Unicode, so another system reads
    /// them as they are written. A symbolic link goes in as the link.
    ///
    /// `onProgress` hears the share of the files' bytes read so far, from 0 to 1. Synchronous; it stops soon after the
    /// task it runs in is cancelled, with ``ArchiveFailure/cancelled``.
    func write(_ entries: [ArchiveEntry], to url: URL, onProgress: @escaping (Double) -> Void) throws(ArchiveFailure)

    /// Takes away the archives that aren't whole yet, and lets no other begin — for an app about to quit.
    func abandonArchives()
}
