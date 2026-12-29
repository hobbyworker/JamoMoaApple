import SwiftUI
import AppKit

/// The one macOS-14 seam for per-window `NSWindow` settings SwiftUI can't
/// express at this deployment target — a probe `NSView` that reaches the
/// host window and applies:
///
/// 1. **`level`** — `.floating` while that window's "always on top" flag is
///    on, `.normal` otherwise. ⟵ **swap point**: the `.windowLevel` scene
///    modifier is macOS 15+; when the deployment target reaches 15, this
///    half collapses into a one-line scene modifier per window.
/// 2. **`isExcludedFromWindowsMenu = false`** (optional) — SwiftUI sets the
///    flag to `true` for `Window` scenes of a menu-bar accessory app, and it
///    survives the switch to `.regular`, leaving those windows invisible to
///    the Dock right-click menu and the app menu's Windows submenu. Clearing
///    it keeps them listed however the app was running when they opened. The
///    `Settings` scene doesn't have the quirk, so its instance opts out. (No
///    SwiftUI replacement even on macOS 15 — this half stays after the swap.)
/// 3. **`title`** (optional, macOS 14 only) — SwiftUI on macOS 14 has no
///    translation for the Settings window's title and names it
///    "<app> Settings" in English whatever the app's language. The Settings
///    instance passes its own title in the app's language. ⟵ **swap point**:
///    goes away when the deployment target reaches 15.
///
/// One shared type instead of a per-window copy on purpose (project OS-version
/// policy): version-driven workarounds live at a **single seam**, so raising
/// the deployment target is a one-file edit, not a hunt across every window's
/// view file.
///
/// Level interplay worth remembering at call sites: AppKit treats
/// `.floating > .normal` as *absolute* z-order — a `.normal` window can never
/// come in front of a `.floating` one no matter how the user clicks. That's
/// why `PreferenceView` floats the Settings window whenever *either* feature
/// window floats; same-level windows respect click-to-front normally.
struct WindowConfigurator: NSViewRepresentable {
    let keepsOnTop: Bool
    /// `false` only for the Settings scene (see point 2 above).
    var clearsWindowsMenuExclusion = true
    /// The Settings scene's title in the app's language, set on macOS 14 only (see point 3 above).
    var macOS14Title: String?

    func makeNSView(context: Context) -> NSView {
        let probe = NSView()
        DispatchQueue.main.async { apply(to: probe) }
        return probe
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { apply(to: nsView) }
    }

    private func apply(to view: NSView) {
        guard let window = view.window else { return }
        window.level = keepsOnTop ? .floating : .normal
        if clearsWindowsMenuExclusion {
            window.isExcludedFromWindowsMenu = false
        }
        if #unavailable(macOS 15) {
            if let macOS14Title, window.title != macOS14Title {
                window.title = macOS14Title
            }
        }
    }
}
