import Foundation

/// Copies a file or a folder, with everything in it, to a new place.
public nonisolated protocol FileCopying: Sendable {
    /// Makes a whole copy, or none: what a failure leaves of one is taken away. Returns how many sockets, pipes and
    /// devices in a copied folder were passed over: they have no contents to copy.
    @discardableResult
    func copyItem(at source: URL, to destination: URL) throws(FileFailure) -> Int

    /// Takes away the copies that aren't whole yet, and lets no other begin — for an app about to quit.
    func abandonCopies()
}
