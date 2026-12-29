import Foundation

/// Reads a file's metadata.
public nonisolated protocol FileMetadataReading: Sendable {
    /// `nil` when the file can't be read (gone, no permission).
    func metadata(of url: URL) -> FileMetadata?
}
