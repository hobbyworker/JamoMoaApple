import AppKit
import SwiftUI
import Presentation

/// The view that fills the menu-bar status item slot. Picked over a plain `Image` because it owns the launch-time window
/// restoration: the label is always evaluated at process start (the status item has to appear in the menu bar before
/// any user interaction), so a `.task` here is the earliest SwiftUI hook that runs unconditionally — `MenuBarExtra`'s
/// *content* closure, by contrast, only fires when the user opens the menu, which is too late to bring restored windows
/// up.
///
/// Being drawn from launch on, it is also the view that opens a window someone outside the screens asked for — a file
/// to open from another app, or a global shortcut for a window that was never opened this session: only a view's
/// `openWindow` can open a scene that has no `NSWindow` yet.
///
/// For the same reason it applies the appearance setting when it changes (``AppearanceMode``) — the app delegate has
/// set the kept one at launch.
///
/// The `hasRestored` guard ensures the boot logic doesn't fire again if the label's body is re-evaluated later (e.g. on
/// appearance changes).
struct StatusBarLabel: View {
    /// Needed by the open-request drain below — same instance the windows use.
    let viewModel: ContentViewModel
    /// An archive requested from Finder needs the window its questions are asked in.
    let compression: FileCompression
    /// Windows the global shortcuts asked for.
    let windowRequests: WindowRequests
    /// Which windows were open at the last quit.
    let restoration: WindowRestoration
    /// Whether developer mode is on — the log window comes back only then.
    let developerLog: DeveloperLog
    /// Told once the launch's windows have been asked for.
    let extraFeature: (any ExtraFeature)?
    /// What the item is called where it is heard and not seen.
    let appName: String

    @AppStorage(AppearanceMode.userDefaultsKey) private var appearance = AppearanceMode.system.keptName

    @Environment(\.openWindow) private var openWindow
    @State private var hasRestored = false

    var body: some View {
        statusItemImage
            .onChange(of: appearance) {
                NSApp.appearance = AppearanceMode(keptName: appearance)?.appearance
            }
            .task {
                guard !hasRestored else { return }
                hasRestored = true
                // What was open at the last quit is kept here; which windows open — with nothing kept too (a fresh
                // install, the launch after a reset) — is ``LaunchWindows``'.
                if LaunchWindows.opens(wasOpen: restoration.storedFlag(for: WindowID.main)) {
                    openWindow(id: WindowID.main)
                }
                if LaunchWindows.opens(wasOpen: restoration.storedFlag(for: WindowID.watchedFolders)) {
                    openWindow(id: WindowID.watchedFolders)
                }
                if LaunchWindows.opensLog(wasOpen: restoration.storedFlag(for: WindowID.log),
                                          developerMode: developerLog.offersWindow) {
                    openWindow(id: WindowID.log)
                }
                // Cold launch via the "Open in JamoMoa" service: the enqueue can precede this view's first evaluation.
                drainPendingOpenIfPossible()
                openWindowToAskAboutArchive()
                // A shortcut pressed before this view first drew.
                openRequestedWindows()
                restoration.hasOpenedLaunchWindows = true
                extraFeature?.launchWindowsOpened()
            }
            // New "Open in JamoMoa" request while running.
            .onChange(of: viewModel.pendingOpenURLs) { drainPendingOpenIfPossible() }
            // A request that arrived mid-operation waits here: `load` no-ops while busy, so retry the moment the busy
            // flag clears instead of silently dropping the batch.
            .onChange(of: viewModel.isBusy) { drainPendingOpenIfPossible() }
            // "Compress" from Finder, or the next of several.
            .onChange(of: compression.isReadyToAsk) { openWindowToAskAboutArchive() }
            // A global shortcut for a window that was never opened this session.
            .onChange(of: windowRequests.pending) { openRequestedWindows() }
    }

    /// Feeds queued service URLs into the review flow once the list is free (``ContentViewModel/startPendingOpen()`` —
    /// which applies the user's quick options exactly like a drop), then brings the window up: activate (accessory apps
    /// don't come forward on their own) and open-or-raise the main window (`openWindow` also covers the cold start,
    /// where no `NSWindow` exists yet to raise).
    private func drainPendingOpenIfPossible() {
        guard viewModel.startPendingOpen() else { return }
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: WindowID.main)
    }

    /// Brings up the window that asks where a requested archive goes (``ArchiveDestinationPrompt``), and shows how the
    /// making goes after.
    private func openWindowToAskAboutArchive() {
        guard compression.isReadyToAsk else { return }
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: WindowID.main)
    }

    /// Opens the windows the shortcuts asked for. The shortcut has already brought the app forward.
    private func openRequestedWindows() {
        for window in windowRequests.take() {
            openWindow(id: WindowID.of(window))
        }
    }

    /// The status item's glyph: a template image named `MenuBarIcon`, when the build's asset catalog has one — template
    /// rendering keeps only the alpha channel, so the system tints it per appearance and menu-active state, the macOS
    /// menu-bar convention. A build without it shows an SF Symbol. The system sizes either for the status item slot, so
    /// no explicit `.frame`.
    @ViewBuilder
    private var statusItemImage: some View {
        // Named after the app: left alone, VoiceOver reads the picture's own name.
        if NSImage(named: "MenuBarIcon") != nil {
            Image("MenuBarIcon", label: Text(verbatim: appName))
        } else {
            Image(systemName: "doc.text")
                .accessibilityLabel(Text(verbatim: appName))
        }
    }
}

/// The colored status dot for the menu's **Watched Folders** item — a plain filled-circle `NSImage`, not an SF Symbol:
/// menu items template-render symbol images (and any `foregroundStyle`), which would flatten the green/gray distinction
/// that is the dot's whole job. `isTemplate = false` keeps AppKit's hands off the color.
private enum WatchStatusDot {
    static func image(active: Bool) -> NSImage {
        let diameter: CGFloat = 8
        let image = NSImage(
            size: NSSize(width: diameter, height: diameter),
            flipped: false
        ) { rect in
            (active ? NSColor.systemGreen : NSColor.systemGray).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Contents of the menu that drops down from the status item.
struct MenuBarContent: View {
    /// For the status dot on the **Watched Folders** item. The menu's content closure is evaluated each time the menu
    /// opens, so the dot is always current — no explicit refresh needed.
    var watchedFolders: WatchedFolderCoordinator
    /// What the build adds to this menu from outside the repository, above **Settings…** — nothing in this
    /// repository's own build.
    let extraFeature: (any ExtraFeature)?

    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        // Named for the *feature* (the manual drop → review → convert flow), not the window-showing action: "Show
        // JamoMoa" made this row read as the app's one true surface and **Watched Folders** as a sub-feature, when
        // they're peer modes — Manual Convert ↔ Watched Folders.
        Button("Manual Convert") {
            // `activate` brings the (otherwise hidden) accessory app forward so the window can become key;
            // `openWindow` shows it if closed and raises it if not.
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: WindowID.main)
        }

        // The watched-folder viewer — a peer feature surface, so it sits in the same group as **Manual Convert**, above
        // the maintenance items. The dot is a status light: green while at least one watch is live, gray otherwise
        // (paused, broken, or no folders). It *trails* the title as an inline Text attachment — the NSMenuItem image
        // slot would put it first, which reads as "<status> Watched Folders" instead of "Watched Folders <status>".
        Button {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: WindowID.watchedFolders)
        } label: {
            Text("Watched Folders")
                + Text(verbatim: "  ")
                + Text(Image(nsImage: WatchStatusDot.image(active: watchedFolders.hasLiveWatch)))
        }
        .accessibilityValue(watchedFolders.hasLiveWatch ? Text("Watching") : Text("Paused"))

        // Separate the primary "show the window" actions from the configuration/maintenance items (settings, and
        // whatever the build adds) below.
        Divider()

        // The log window is a *developer-mode only* surface — its entry is Settings ▶ Developer (the **Open Log
        // Window** button there), not the always-visible menu bar.

        if let extraFeature {
            extraFeature.menuItems()
        }

        // No `.keyboardShortcut(",")` here: a MenuBarExtra shortcut never reaches `NSApp.mainMenu` (measured — see
        // ``CommandQShortcut``), so the chord only fired while this menu was already open, where the row is one click
        // away anyway. All it did was print a ⌘, next to the item that didn't mean what it looked like. The app menu's
        // own **Settings… ⌘,** is untouched — that one is macOS's standard Settings chord and works app-wide.
        //
        // The gear is the picture macOS gives its standard Settings item. macOS 27 hides menu-item images by default
        // and shows only that standard one — which SwiftUI's item isn't, as far as AppKit can tell — so `.titleAndIcon`
        // asks for it to be always visible (`preferredImageVisibility = .visible`).
        Button("Settings…", systemImage: "gear") {
            // Same dance as **Manual Convert** — accessory apps need an explicit activate so the just-opened Settings
            // window can key.
            NSApp.activate(ignoringOtherApps: true)
            openSettings()
        }
        .labelStyle(.titleAndIcon)

        Divider()

        // **This item is the way out of the app** — clicked, never typed. The `.keyboardShortcut("q")` it used to carry
        // was *not* what quit the app from the windows (measured: a MenuBarExtra shortcut never reaches
        // `NSApp.mainMenu`, so it only fired while this menu was already open — the app menu's auto-generated Quit item
        // was the one binding ⌘Q app-wide, see the `.appTermination` override in ``JamoMoaApp/body``). It's dropped
        // anyway: an accelerator that quits the moment the menu opens is the same one-keystroke accident, just a
        // narrower one.
        Button("Quit") {
            NSApplication.shared.terminate(nil)
        }
    }
}
