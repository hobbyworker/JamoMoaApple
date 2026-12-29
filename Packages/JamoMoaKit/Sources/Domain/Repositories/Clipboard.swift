import Foundation

/// The general clipboard.
@MainActor
public protocol Clipboard: AnyObject {
    /// Replaces what the clipboard holds with `text`.
    func copy(_ text: String)
}
