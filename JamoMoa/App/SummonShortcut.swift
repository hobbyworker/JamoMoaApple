import Presentation

/// The global shortcuts' entry point: what pressing one does. Which chord each is set to, and how the system is asked to
/// deliver it, is the shortcuts' own business (``SummonShortcutsViewModel``); bringing the window forward is the
/// screens' (``FeatureWindows``).
@MainActor
enum SummonShortcut {
    /// Installed once, from `applicationDidFinishLaunching` — with the run loop up, the earliest point the system's
    /// hotkey machinery should be touched.
    static func install(_ shortcuts: SummonShortcutsViewModel, requests: WindowRequests) {
        shortcuts.onPress { window in
            FeatureWindows.bringForward(window, requests: requests)
        }
    }
}
