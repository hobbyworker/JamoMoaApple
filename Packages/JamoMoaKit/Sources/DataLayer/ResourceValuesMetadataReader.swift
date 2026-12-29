import Domain
import Foundation

/// ``FileMetadataReading`` through `URL` resource values. Names never come from here — `URL` decomposes them — but
/// dates, sizes and kinds carry no normalization risk.
public nonisolated struct ResourceValuesMetadataReader: FileMetadataReading {
    public init() {}

    public func metadata(of url: URL) -> FileMetadata? {
        let keys: Set<URLResourceKey> = [
            .fileSizeKey, .contentModificationDateKey, .creationDateKey, .addedToDirectoryDateKey,
        ]
        return SystemPath.underEitherSpelling(url.path) { path in
            let item = SystemPath.url(of: SystemPath.reaching(path))
            guard let values = try? item.resourceValues(forKeys: keys) else { return nil }
            return FileMetadata(
                // Asked apart: the system tells an item's kind by its whole path, and has none for one that is too
                // long.
                kind: try? item.resourceValues(forKeys: [.localizedTypeDescriptionKey]).localizedTypeDescription,
                size: values.fileSize,
                modified: values.contentModificationDate,
                created: values.creationDate,
                added: values.addedToDirectoryDate
            )
        }
    }
}
