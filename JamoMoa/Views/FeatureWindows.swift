import AppKit
import Presentation

/// The feature windows as AppKit has them, for what can't be reached through SwiftUI. SwiftUI's `Window("…", id:)` scene
/// puts the scene id on the underlying `NSWindow.identifier`, so a window is found by the same ``WindowID`` string the
/// scenes are declared with — here, and nowhere outside the screens.
@MainActor
enum FeatureWindows {
    /// Brings a feature window to the front from outside any view body — a global shortcut, pressed while another app
    /// is in front.
    ///
    /// `activate(ignoringOtherApps:)` is what makes the accessory app come to the front; without it, the window would
    /// surface but stay behind the active app.
    static func bringForward(_ window: FeatureWindow, requests: WindowRequests) {
        NSApp.activate(ignoringOtherApps: true)
        guard let existing = NSApp.windows.first(where: {
            $0.identifier?.rawValue == WindowID.of(window)
        }) else {
            // Cold start: the scene has never been opened this session, so there is no `NSWindow` to raise, and only a
            // view can open a scene — the status item's label, drawn from launch on, opens it.
            requests.open(window)
            return
        }
        if existing.isMiniaturized { existing.deminiaturize(nil) }
        existing.makeKeyAndOrderFront(nil)
    }
}

/// Window actions that aren't reachable through SwiftUI. Separate from the
/// call sites so the behavior is nameable in prose (and from a test) rather
/// than buried in a closure.
@MainActor
enum WindowCommands {
    /// Close the front window, exactly as ⌘W would elsewhere. Returns
    /// whether a window was actually asked to go.
    ///
    /// `keyWindow` first, `mainWindow` as the fallback for the moment right
    /// after activation when nothing has taken key yet. The **closable
    /// guard** is what keeps this quiet in the cases where a window can't
    /// go: sheets (`QuickOptionsCustomizer`, `LicensesSheet`) and modal
    /// `NSAlert`s (the language-change relaunch prompt) are key while up and
    /// carry no close button, and `performClose` on one of those does
    /// nothing but beep. Their own dismissal is esc / their buttons.
    @discardableResult
    static func closeFront() -> Bool {
        close(NSApp.keyWindow ?? NSApp.mainWindow)
    }

    /// The half of ``closeFront()`` that doesn't depend on which window is
    /// key — split out so the closable guard is reachable from a test
    /// without staging real focus.
    @discardableResult
    static func close(_ window: NSWindow?) -> Bool {
        guard let window, window.styleMask.contains(.closable) else { return false }
        // `performClose`, not `close()`: it runs the same path the red
        // button does, consulting `windowShouldClose` on the way. (Both post
        // `willClose`, so ``WindowOpenStateTracker`` records the close
        // either way — the delegate is the difference.)
        window.performClose(nil)
        return true
    }
}
