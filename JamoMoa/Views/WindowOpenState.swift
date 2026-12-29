import AppKit
import SwiftUI
import Presentation

/// Stable scene identifiers, used with `@Environment(\.openWindow)`.
enum WindowID {
    static let main = "jamomoa.main"
    static let log = "jamomoa.log"
    static let watchedFolders = "jamomoa.watchedfolders"

    /// The scenes whose being open is kept between launches — what the quit snapshot records
    /// (``WindowRestoration/recordAtQuit(_:keepsState:)``).
    static let tracked: Set<String> = [main, watchedFolders, log]

    /// A feature window's scene.
    static func of(_ window: FeatureWindow) -> String {
        switch window {
        case .manualConvert: main
        case .watchedFolders: watchedFolders
        }
    }
}

/// Which windows were open, kept between launches so the next launch opens the same set — view state the screens keep
/// for themselves: no view model reads it, it moves no rule, and it doesn't travel with a settings export. One
/// `UserDefaults` flag per tracked window id, derived from the id, so another scene means one tracker in its content
/// view plus one entry in ``WindowID/tracked`` (the quit snapshot) and the launch restore (``StatusBarLabel``).
///
/// Written live by each window's ``WindowOpenStateTracker`` and in one snapshot at quit (``recordAtQuit(_:keepsState:)``,
/// which the app delegate calls); read at launch. `UserDefaults` rather than `@AppStorage`: the writers are AppKit's
/// window notifications and the quit, outside any view. The defaults are the ones the screens' `@AppStorage` uses.
///
/// Made once by the composition root and handed to the app delegate and the windows.
@MainActor
@Observable
final class WindowRestoration {
    /// Set the moment a graceful quit begins: SwiftUI then closes every scene window, and the trackers must ignore that
    /// `willClose` storm or their `false` writes would overwrite the quit snapshot just taken.
    @ObservationIgnored private(set) var isTerminating = false

    /// One launch, one suppression decision — later attaches of the same scene are user-initiated opens and must never
    /// be closed on sight (see ``WindowOpenStateTracker/suppressesLaunchAutoOpen``).
    @ObservationIgnored var hasHandledLaunchAutoOpen = false

    /// Whether the windows this launch opens have been asked for — set once, by ``StatusBarLabel``. What a window asks
    /// the user waits for it: one that opens after would come up over the question.
    var hasOpenedLaunchWindows = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The stored flag — three states, of which only two are a `Bool`. `nil` means nobody has quit with an opinion yet:
    /// a fresh install, or the launch after a settings reset emptied the domain. What that means for the launch is
    /// ``LaunchWindows``' to say.
    func storedFlag(for windowID: String) -> Bool? {
        defaults.object(forKey: Self.key(for: windowID)) as? Bool
    }

    func record(_ isOpen: Bool, for windowID: String) {
        defaults.set(isOpen, forKey: Self.key(for: windowID))
    }

    /// The quit-time snapshot: whether each tracked window is up, taken while the windows still are — unless
    /// `keepsState` says the settings must be left alone (a reset just emptied them). Either way the live trackers stop
    /// recording from here on (``isTerminating``): SwiftUI is about to close every window.
    func recordAtQuit(_ windows: [NSWindow], keepsState: Bool) {
        isTerminating = true
        guard keepsState else { return }
        for window in windows {
            guard let id = window.identifier?.rawValue, WindowID.tracked.contains(id) else { continue }
            record(window.isVisible, for: id)
        }
    }

    private static func key(for windowID: String) -> String {
        "windowOpen.\(windowID)"
    }
}

/// Live-records a tracked `Window` scene's open/closed state the moment it changes, complementing the graceful-quit
/// snapshot (``WindowRestoration/recordAtQuit(_:keepsState:)``, from `AppDelegate.applicationShouldTerminate`):
/// Xcode's Stop/Run (⌘R) kills the process with *no* delegate callbacks, so a window opened mid-session was invisible
/// to restoration until the next graceful quit — the watched window "never came back" under ⌘R while the main window
/// (whose flag happened to be stored true) did. The peer windows must restore symmetrically.
///
/// A probe in each tracked window's content records `true` on attach and on `didBecomeKey` (SwiftUI can reuse the same
/// `NSWindow` on reopen without remaking this view), `false` on `willClose`. App termination tears windows down without
/// `willClose`, so the quit snapshot still owns that path — the two mechanisms don't fight.
struct WindowOpenStateTracker: NSViewRepresentable {
    let windowID: String
    let restoration: WindowRestoration
    /// `true` only on the **first** `Window` scene (Manual Convert): macOS 14 SwiftUI auto-presents that scene at every
    /// launch with no opt-out (`defaultLaunchBehavior(.suppressed)` is macOS 15+), which broke restoration symmetry — a
    /// main window closed before quit reappeared anyway while the watched window honored its stored state. With this
    /// set, the first attach after launch checks the stored flag and closes the freshly auto-opened window again when the
    /// user had it closed; `viewDidMoveToWindow` runs before the window is ordered on screen, so there is nothing to
    /// flash.
    var suppressesLaunchAutoOpen = false

    func makeCoordinator() -> Coordinator {
        Coordinator(windowID: windowID, restoration: restoration, suppressesLaunchAutoOpen: suppressesLaunchAutoOpen)
    }

    func makeNSView(context: Context) -> NSView {
        // `viewDidMoveToWindow`, not a `DispatchQueue.main.async` probe: the async hop can run before the view is in a
        // window (attach(nil) → no-op) and nothing retries after — the configurators get away with that because state
        // changes keep calling their `updateNSView`; this tracker gets no further updates and silently never attached.
        let probe = WindowResolvingProbe()
        probe.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return probe
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Calls back the moment AppKit puts the view into (or takes it out of) a window — the deterministic version of
    /// "when is `view.window` set".
    final class WindowResolvingProbe: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }

    @MainActor
    final class Coordinator {
        private let windowID: String
        private let restoration: WindowRestoration
        private let suppressesLaunchAutoOpen: Bool
        private weak var observedWindow: NSWindow?
        /// The window observers, removed when the coordinator goes — the holder's own `deinit` balances them.
        private let observers = NotificationObservers()

        init(windowID: String, restoration: WindowRestoration, suppressesLaunchAutoOpen: Bool) {
            self.windowID = windowID
            self.restoration = restoration
            self.suppressesLaunchAutoOpen = suppressesLaunchAutoOpen
        }

        func attach(to window: NSWindow?) {
            guard let window, window !== observedWindow else { return }
            observers.removeAll()
            observedWindow = window
            // The flags decide which windows come back. The system's own restoration would add to them — after a crash,
            // or with "Close windows when quitting" off — a window that shouldn't open, such as the log window once
            // developer mode is off.
            window.isRestorable = false

            let windowID = self.windowID
            let restoration = self.restoration

            // Decide before recording anything: is this the launch auto-open of a window the user had closed?
            var closesAutoOpenedWindow = false
            if suppressesLaunchAutoOpen, !restoration.hasHandledLaunchAutoOpen {
                restoration.hasHandledLaunchAutoOpen = true
                // The same decision the status item's launch restore asks for — closed only when it shouldn't open.
                closesAutoOpenedWindow = !LaunchWindows.opens(wasOpen: restoration.storedFlag(for: windowID))
            }

            // The blocks run on the main queue — `MainActor.assumeIsolated` states it, and checks it.
            observers.add(NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    // Termination closes every window — that's the quit snapshot's story, not a user closing this one.
                    guard !restoration.isTerminating else { return }
                    restoration.record(false, for: windowID)
                }
            })
            observers.add(NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    restoration.record(true, for: windowID)
                }
            })

            if closesAutoOpenedWindow {
                // A synchronous `close()` here doesn't stick — this runs before SwiftUI's launch presentation, which
                // then shows the window regardless (verified empirically). So: make it invisible immediately (no
                // one-frame flash), let the presentation finish, and close on the next runloop turn — which SwiftUI
                // treats like a user close and respects. Alpha is restored after the close so a later real open of the
                // same reused `NSWindow` isn't a ghost.
                window.alphaValue = 0
                DispatchQueue.main.async {
                    window.close()
                    window.alphaValue = 1
                }
            } else {
                // The scene's content just mounted into a window — it's open.
                restoration.record(true, for: windowID)
            }
        }
    }
}

/// Block-based notification observers, removed together — on ``removeAll()`` or when the holder goes. A nonisolated
/// holder of its own so that whoever keeps it needs no `deinit`: a main-actor class's `deinit` is nonisolated and
/// can't read its non-`Sendable` observers. Its owner reaches it from one actor only.
nonisolated final class NotificationObservers {
    private var tokens: [NSObjectProtocol] = []

    func add(_ token: NSObjectProtocol) {
        tokens.append(token)
    }

    func removeAll() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens.removeAll()
    }

    deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
    }
}
