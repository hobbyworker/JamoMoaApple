import AppKit
import Domain

/// ``Clipboard`` on the general pasteboard.
@MainActor
public final class GeneralPasteboard: Clipboard {
    public init() {}

    public func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
