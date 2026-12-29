import Foundation

/// Files the user chose in an open or save panel — a settings file, an exported log.
public nonisolated protocol UserFiles: Sendable {
    /// Writes `data` to `url` in one piece, replacing what was there.
    func write(_ data: Data, to url: URL) throws(FileFailure)
    func read(from url: URL) throws(FileFailure) -> Data
}
