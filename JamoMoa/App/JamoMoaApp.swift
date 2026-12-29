import SwiftUI
import AppKit
import AppIntents
import Presentation

/// Bridges the SwiftUI App lifecycle to a classic AppKit delegate so we can
/// hook lifecycle phases SwiftUI doesn't surface directly.
///
/// - `applicationWillFinishLaunching` — *earliest* point where `NSApp` is
///   guaranteed to be set, the only place safe to call
///   `setActivationPolicy`. SwiftUI's `App.init()` runs too early: `NSApp`
///   is still `nil` (the IUO global hasn't been wired up yet), so touching
///   it crashes. Used here to honor the persisted Dock-icon preference from
///   launch onward: the app starts as an ordinary app (`LSUIElement = NO`,
///   so a launch from the Dock or Finder brings it to the front) and turns
///   into a menu-bar accessory here when the user turned the Dock icon off.
/// - `applicationDidFinishLaunching` — by this point the run loop is up,
///   making it safe to register Carbon hotkeys via the `KeyboardShortcuts`
///   package. Registering earlier (e.g. inside `willFinishLaunching`) is
///   undefined for Carbon's event queue.
///
/// SwiftUI makes the delegate itself, with `init()`, so its dependencies
/// arrive as a property: `JamoMoaApp.init` sets ``container`` before any
/// delegate callback runs.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var container: AppContainer?
    /// The kept appearance — `nil` follows the system.
    var appearance: AppearanceMode?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Snappier tooltips app-wide: macOS's default initial delay (1.5s,
        // which AppKit's tooltip manager reads from this key in milliseconds)
        // made the table cells' `.help` tooltips look broken — users hover,
        // see nothing, and move on (the tooltips were always fine, only
        // slow). 250ms is the floor worth having: shorter and
        // tooltips start popping while the cursor merely transits the table,
        // so this is as fast as it can be without that noise. The
        // *registration* domain keeps this process-local and unpersisted —
        // the user's system-wide setting is untouched. Milliseconds.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 250])
        // Before any window is drawn, so none shows the system's first.
        NSApp.appearance = appearance?.appearance
        // The kept Dock-icon choice, from launch onward — the app starts as an
        // ordinary app and becomes a menu-bar accessory here only when the
        // user turned the Dock icon off.
        container?.appSettings.applyDockIcon()
        // Before `didFinish`: a service invoked while the app isn't running
        // cold-launches it and delivers the message right after launch — the
        // provider must already be in place.
        NSApp.servicesProvider = container?.serviceProvider
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let container else { return }
        SummonShortcut.install(container.summonShortcuts, requests: container.windowRequests)
        // ⌘Q → close the front window. Here rather than in `willFinish` for
        // symmetry with the hotkeys above; a local monitor has no ordering
        // requirement of its own beyond "before the user can type".
        CommandQShortcut.install()
        // One-time system prompt on first launch (no-op once decided) — the
        // onboarding moment, not mid-workflow from a Finder service where
        // the prompt's provenance is unclear. See ``NotificationBanners``.
        container.banners?.installBannerPolicy()
        Task { await container.notifications.requestPermission() }
        // Resolve bookmarks, start the FSEvents watches, and run the catch-up
        // scan for files added while the app wasn't running. Here (not in
        // `App.init`) so the run loop is up and launch isn't blocked on I/O.
        container.watchedFolders.start()
    }

    /// Hands the windows to the quit snapshot
    /// (``WindowRestoration/recordAtQuit(_:keepsState:)``) so the next launch
    /// can restore the same set of open windows — unless the settings must be
    /// left alone (``AppSettingsViewModel/keepsStateAtQuit``).
    ///
    /// **`applicationShouldTerminate`, not `applicationWillTerminate`** —
    /// verified empirically: SwiftUI closes its scene windows
    /// *before* `willTerminate` runs, so a snapshot there records every
    /// window as closed and restoration never fires (the old
    /// `willTerminate` version of this method silently never worked; the
    /// main window only ever reappeared because SwiftUI auto-presents the
    /// first `Window` scene at launch). Here the windows are still up and
    /// `isVisible` is truthful.
    ///
    /// SwiftUI's `Window(_:id:)` propagates the scene id onto
    /// `NSWindow.identifier` (the same handle ``SummonShortcut`` uses), so
    /// an id → isVisible map is the simplest possible state to persist.
    ///
    /// Then the work with files ends where it can be left: a rename under way is finished, a copy or a zip that isn't
    /// whole is taken away. Waiting for it takes a moment at most, and nothing asks: a quit is a quit.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let container else { return .terminateNow }
        container.windowRestoration.recordAtQuit(NSApp.windows, keepsState: container.appSettings.keepsStateAtQuit)
        container.fileWork.end()
        return .terminateNow
    }
}

@main
struct JamoMoaApp: App {
    /// SwiftUI's standard way to attach an `NSApplicationDelegate` to an App.
    /// Drives ``AppDelegate/applicationWillFinishLaunching(_:)`` above; we
    /// don't read the projected value, the adaptor's existence is enough.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    /// Everything the app runs on — view models, the watched-folder engine,
    /// the entry points' parts — built once by ``CompositionRoot``. Hoisted to
    /// the App so every window reads and writes the *same* instances: flipping
    /// a toggle in one place is visible everywhere immediately.
    @State private var container: AppContainer

    init() {
        let container = CompositionRoot.makeContainer()
        _container = State(initialValue: container)
        // Hand the parts to what SwiftUI and the system create on their own:
        // the delegate (made with `init()` — so by property, before any of its
        // callbacks) and the App Intents (resolved by type from the
        // framework's registry).
        appDelegate.container = container
        // The app itself is outside the scenes' environment, so the screens' type reads the choice where they keep it.
        appDelegate.appearance = AppearanceMode.kept(in: container.appStorage)
        AppDependencyManager.shared.add(dependency: container.fileConversion)
        AppDependencyManager.shared.add(dependency: container.developerLog)
    }

    var body: some Scene {
        // The scenes are the screens' (Views/AppScenes.swift); the body puts them together, the Manual Convert window
        // first — SwiftUI auto-presents the first `Window` scene at launch. Each keeps its view state where the app keeps
        // its settings.
        ManualConvertWindow(viewModel: container.contentViewModel,
                            compression: container.compression,
                            quickOptions: container.quickOptions,
                            rowActions: container.rowActions,
                            fileDetails: container.fileDetails,
                            expansionPopup: container.expansionPopup,
                            extraFeature: container.extraFeature,
                            restoration: container.windowRestoration,
                            appInfo: container.appInfo)
            .defaultAppStorage(container.appStorage)

        WatchedFoldersWindow(coordinator: container.watchedFolders,
                             viewModel: container.contentViewModel,
                             fileDetails: container.fileDetails,
                             expansionPopup: container.expansionPopup,
                             quickOptions: container.watchedQuickOptions,
                             rowActions: container.watchedRowActions,
                             extraFeature: container.extraFeature,
                             appInfo: container.appInfo,
                             restoration: container.windowRestoration)
            .defaultAppStorage(container.appStorage)

        DeveloperLogWindow(log: container.developerLog, appInfo: container.appInfo,
                           restoration: container.windowRestoration)
            .defaultAppStorage(container.appStorage)

        // Preferences. Lives in the same accessory realm as the main window —
        // no activation-policy flip, no Dock icon, no app menu. Reached only
        // via the status item's **Settings…** entry; the **About** tab is reached
        // by selecting it in the sidebar after opening.
        Settings {
            PreferenceView(viewModel: container.contentViewModel,
                           quickOptions: container.quickOptions,
                           watchedQuickOptions: container.watchedQuickOptions,
                           rowActions: container.rowActions,
                           watchedRowActions: container.watchedRowActions,
                           appSettings: container.appSettings,
                           notifications: container.notifications,
                           summonShortcuts: container.summonShortcuts,
                           extraPanes: container.extraPanes,
                           extraFeature: container.extraFeature,
                           developerLog: container.developerLog,
                           appInfo: container.appInfo)
        }
        .defaultAppStorage(container.appStorage)

        // The status item that's always visible in the menu bar — the one
        // surface of the app that the activation policy never touches.
        MenuBarExtra {
            MenuBarContent(watchedFolders: container.watchedFolders, extraFeature: container.extraFeature)
        } label: {
            StatusBarLabel(viewModel: container.contentViewModel, compression: container.compression,
                           windowRequests: container.windowRequests,
                           restoration: container.windowRestoration, developerLog: container.developerLog,
                           extraFeature: container.extraFeature, appName: container.appInfo.displayName)
        }
        .defaultAppStorage(container.appStorage)
    }
}
