import Foundation

/// What a name copy puts on the clipboard: the composed (NFC) form or the name as it is on disk, with or without its
/// extension. A folder is always copied whole — a dot in a folder's name is part of its identity (`MyApp.app`,
/// `Project.scptd`), not a separable suffix.
public nonisolated enum CopiedName {
    public static func text(
        normalizedName: String,
        currentName: String,
        isDirectory: Bool,
        composed: Bool,
        includesExtension: Bool
    ) -> String {
        let base = composed ? normalizedName : currentName
        if includesExtension || isDirectory {
            return base
        }
        return (base as NSString).deletingPathExtension
    }
}
