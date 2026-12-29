import SwiftUI
import Presentation

/// The drop/review window. The app starts as an ordinary app (`LSUIElement = NO` — Dock icon and app menu); the app
/// delegate applies the kept Dock choice on every launch, and ``DockIconToggle`` in Preferences flips it at runtime
/// between `.regular` and `.accessory` (menu bar only). The status item is always visible in both modes.
///
/// Titled by *feature* ("Manual Convert" — the key the menu-bar item uses), not by app name: with two peer windows (this
/// and Watched Folders), a bare app-name title made this one look like the whole app and the other like an appendage.
/// Summon/restore go through `NSWindow.identifier` (`WindowID.main`), so the title is free to change.
///
/// The app's body puts it **first**: SwiftUI auto-presents the first `Window` scene at launch, which the launch restore
/// relies on (``WindowOpenStateTracker/suppressesLaunchAutoOpen``).
struct ManualConvertWindow: Scene {
    let viewModel: ContentViewModel
    let compression: FileCompression
    let quickOptions: QuickOptionsSelection
    let rowActions: RowActionSelection
    let fileDetails: FileDetails
    let expansionPopup: ExpansionPopupPanel
    let extraFeature: (any ExtraFeature)?
    let restoration: WindowRestoration
    let appInfo: AppInfo

    var body: some Scene {
        Window("Manual Convert", id: WindowID.main) {
            ContentView(
                viewModel: viewModel,
                compression: compression,
                quickOptions: quickOptions,
                rowActions: rowActions,
                fileDetails: fileDetails,
                expansionPopup: expansionPopup,
                extraFeature: extraFeature,
                restoration: restoration,
                appInfo: appInfo
            )
        }
        // What a window with no remembered frame opens at: a fresh install,
        // or the first launch after a settings reset. Tall enough that
        // ``QuickOptionsBar`` isn't already scrolling on arrival — that panel
        // is capped at `height - 340`, so the 380 minimum left it 40pt for a
        // list that wants ~160 and it came up scrolled. The 380 floor stays:
        // shrink to it deliberately and the scrolling is then the point.
        .defaultSize(width: 720, height: 620)
        .windowResizability(.contentSize)
        .commands {
            AppMenuCommands(appInfo: appInfo, extraFeature: extraFeature)
        }
    }
}

/// The app menu's **About** and **Quit** items, replaced, and a feature's rows above **Settings…**.
struct AppMenuCommands: Commands {
    let appInfo: AppInfo
    let extraFeature: (any ExtraFeature)?

    var body: some Commands {
        // In `.regular` activation policy (Dock icon turned on), macOS
        // would otherwise auto-generate an **About JamoMoa** menu item
        // that opens its default icon-and-version mini-window. We already
        // have a richer About tab in Settings covering the same ground
        // (icon, name, version, help, licenses, copyright);
        // replacing `.appInfo` here unifies both entry points onto that
        // single surface. In accessory mode there's no app menu bar to
        // host this item, so the override is a no-op then — harmless.
        CommandGroup(replacing: .appInfo) {
            AboutMenuItem(appInfo: appInfo)
        }

        // The same rows the menu bar's menu has above **Settings…**, in the
        // same place here — one group with Settings, the feature's on top.
        CommandGroup(before: .appSettings) {
            if let extraFeature {
                extraFeature.menuItems()
            }
        }

        // **⌘Q must not quit.** The app is a menu-bar resident whose
        // windows are ordinary work surfaces — ⌘Q typed in Manual
        // Convert / Watched Folders / Settings reads as "close this
        // window" to the user, but would kill the whole app (watches
        // stop, status item disappears). Quitting is a deliberate act:
        // clicking **Quit** in the status-item menu, or this item.
        //
        // The *shortcut* is what's taken off, not the item — a Button
        // that declares no `keyboardShortcut` regenerates the app menu's
        // Quit entry with an empty key equivalent, so nothing in this
        // app's menus displays ⌘Q anymore. Deleting the item instead
        // would leave regular mode (Dock icon on) with no menu-bar way
        // out, which every Mac app is expected to have.
        //
        // **Replaced here, not stripped at runtime.** Reaching into
        // `NSApp.mainMenu` to clear the Quit item's key equivalent looks
        // equivalent and isn't: SwiftUI rebuilds the whole app menu when
        // scenes change, so it becomes a chase, re-clearing what keeps
        // coming back, and ⌘Q was measured reappearing on screen through
        // the gap. Declaring the item without a shortcut means there is
        // nothing to chase.
        //
        // This override matters even in accessory mode, where there is
        // no visible app menu at all: `NSApplication.sendEvent` still
        // routes key equivalents through `NSApp.mainMenu`, which SwiftUI
        // builds either way. That invisible menu is exactly what was
        // quitting the app from every window.
        //
        // Deliberately **not** a veto in `applicationShouldTerminate`:
        // that also catches Dock ▸ Quit, logout/restart, and the quit
        // Apple event another app sends — an installer replacing this
        // one, say — so it can't be added without punching a hole for
        // each of those first.
        //
        // What ⌘Q *does* now — close the front window — is not a menu
        // item at all; it's the shell's `CommandQShortcut`.
        CommandGroup(replacing: .appTermination) {
            QuitMenuItem(appInfo: appInfo)
        }
    }
}

/// The watched-folder viewer: folder list + Finder-synced contents + drop-to-copy. Peer of the main window in rank (both
/// are primary feature surfaces), but the *engine* lives on the coordinator and keeps running with this window closed.
struct WatchedFoldersWindow: Scene {
    let coordinator: WatchedFolderCoordinator
    let viewModel: ContentViewModel
    let fileDetails: FileDetails
    let expansionPopup: ExpansionPopupPanel
    let quickOptions: QuickOptionsSelection
    let rowActions: RowActionSelection
    let extraFeature: (any ExtraFeature)?
    let appInfo: AppInfo
    let restoration: WindowRestoration

    var body: some Scene {
        Window("Watched Folders", id: WindowID.watchedFolders) {
            WatchedFoldersView(coordinator: coordinator,
                               viewModel: viewModel,
                               fileDetails: fileDetails,
                               expansionPopup: expansionPopup,
                               quickOptions: quickOptions,
                               rowActions: rowActions,
                               extraFeature: extraFeature,
                               appInfo: appInfo,
                               restoration: restoration)
            }
        // No smaller than the content's minimum with the title bar over it (440 + 32). Without a size of its own the
        // window is offered one that is, and SwiftUI then never names its frame: where the window was put isn't kept.
        .defaultSize(width: 900, height: 480)
        .windowResizability(.contentSize)
    }
}

/// Developer-mode log window. Independent of the main window's lifecycle and own "always on top" state; the entry
/// points that *open* it are gated by developer mode — so the item every `Window` gets in the Window menu goes: it
/// would open an empty log with the mode off. The menu still lists the window while it is open.
///
/// Titled "<app name> Log" (not just "Log") so the Dock's right-click window list and the app's Windows submenu give
/// enough context to tell this apart from other apps' log windows.
struct DeveloperLogWindow: Scene {
    let log: DeveloperLog
    let appInfo: AppInfo
    let restoration: WindowRestoration

    var body: some Scene {
        Window(Text("\(appInfo.displayName) Log"), id: WindowID.log) {
            LogWindowView(log: log, appInfo: appInfo, restoration: restoration)
            }
        .windowResizability(.contentSize)
        .commandsRemoved()
    }
}
