import Foundation

/// What the system says about a file besides its name — for showing and sorting. Dates, sizes and kinds carry no
/// normalization risk; that is about names only.
public nonisolated struct FileMetadata: Sendable, Equatable {
    /// The kind as the file manager words it ("JPEG image").
    public var kind: String?
    /// Bytes on disk. The system reports none for a folder.
    public var size: Int?
    public var modified: Date?
    public var created: Date?
    /// When the file was put in its folder.
    public var added: Date?

    public init(kind: String? = nil, size: Int? = nil, modified: Date? = nil, created: Date? = nil,
                added: Date? = nil) {
        self.kind = kind
        self.size = size
        self.modified = modified
        self.created = created
        self.added = added
    }
}
