import Foundation

/// Shows files where they are, in the file manager.
@MainActor
public protocol FileRevealing: AnyObject {
    /// Opens the files' folders with every one of them selected.
    func reveal(_ urls: [URL])
}
