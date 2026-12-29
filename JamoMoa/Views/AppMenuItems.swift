import AppKit
import SwiftUI
import Presentation

/// App-menu **JamoMoa에 관하여** replacement (only visible in `.regular` activation policy — the user's flipped on the
/// Dock icon). Routes to the existing About tab in Settings so the About surface is one place. Setting the AppStorage key
/// *before* calling `openSettings()` lets ``PreferenceView`` read the new selection on its next render — works whether
/// the Settings window is already open (live re-render via the `@AppStorage` observer) or closed (newly-instantiated
/// content reads the freshly-written value).
struct AboutMenuItem: View {
    /// The localized app name — the same the About pane's title row shows.
    let appInfo: AppInfo

    @Environment(\.openSettings) private var openSettings
    @AppStorage(PreferenceView.tabSelectionKey)
    private var selectionRaw: String = PreferenceTab.general.keptName

    var body: some View {
        // `Text("\(appName)에 관하여")` interpolates into the `LocalizedStringKey` `"About %@"` — already in
        // `Localizable.xcstrings` with en/ja/vi translations ("About %@", "%@について", "Giới thiệu về %@").
        Button {
            selectionRaw = PreferenceTab.about.keptName
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        } label: {
            Text("About \(appInfo.displayName)")
        }
    }
}

/// App-menu **Quit JamoMoa** replacement (visible only in `.regular` activation policy). Identical in effect to macOS's
/// own Quit item — same wording, same `terminate(_:)` — with the **⌘Q key equivalent deliberately left off**; see the
/// `.appTermination` override in ``JamoMoaApp/body`` for why. Peer of the status-item menu's **Quit**, which is the entry
/// point a menu-bar-resident app's users actually reach.
struct QuitMenuItem: View {
    let appInfo: AppInfo

    var body: some View {
        // Interpolating the name makes this a `LocalizedStringKey` of `"Quit %@"`, whose translations are macOS's own
        // per-locale wording ("%@ 종료", "%@を終了") — verified byte-identical to the title of the auto-generated item
        // this replaces, so the swap is invisible to the user (`QuitShortcutTests.appMenuStillOffersQuit` passes against
        // both).
        Button {
            NSApp.terminate(nil)
        } label: {
            Text("Quit \(appInfo.displayName)")
        }
    }
}
