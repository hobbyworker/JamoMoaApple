import AppKit
import Domain
import ServiceManagement

/// ``AppSystem`` on macOS: Login Items through `SMAppService`, the Dock icon through the activation policy, the next
/// launch's languages through the app's defaults, a fresh instance through Launch Services, and quitting through
/// `NSApplication`.
@MainActor
public final class MacAppSystem: AppSystem {
    private let appURL: URL
    private let settings: SettingsDomain
    private let sleep: @Sendable (Duration) async throws -> Void

    /// - Parameters:
    ///   - appURL: the app's own bundle — what a relaunch opens.
    ///   - settings: the app's, which keep the next launch's languages.
    ///   - sleep: the wait between looks at whether a new instance is up — handed in, like the clock.
    public init(appURL: URL, settings: SettingsDomain, sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.appURL = appURL
        self.settings = settings
        self.sleep = sleep
    }

    public var launchesAtLogin: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setLaunchesAtLogin(_ on: Bool) throws(FileFailure) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            throw FileFailure(systemError: error)
        }
    }

    /// `.regular` shows the Dock icon and the app menu bar; `.accessory` keeps the app to its status item. The flip
    /// is immediate — no relaunch.
    public func showDockIcon(_ shows: Bool) {
        NSApp.setActivationPolicy(shows ? .regular : .accessory)
    }

    /// The system's own key for the app's languages, in the app's defaults — read once at launch.
    public func setPreferredLanguages(_ codes: [String]?) {
        settings.defaults.setPreferenceValue(codes.map { .array($0.map(PreferenceValue.string)) },
                                             forKey: SettingKeys.appleLanguages)
    }

    /// `NSWorkspace.openApplication` rather than spawning `/usr/bin/open` through `Process`: the latter requires
    /// escaping the sandbox, while Launch Services is sandbox-safe. `createsNewApplicationInstance` is the critical
    /// flag — without it Launch Services notices the app is already running and just activates this instance.
    ///
    /// Launch Services never brings a menu-bar app forward, so the new instance would come up behind whatever app is
    /// in front once this one quits. This instance is in front — the user just asked for the relaunch — and hands the
    /// front to the new one before it goes. The new instance can't be told it is a relaunch and come forward itself:
    /// from a sandboxed app, the arguments a launch is given never reach the app it opens.
    ///
    /// With the Dock icon on, this instance gives its icon up first: the Dock adds a second one for an app that opens
    /// while another instance of it has one, and keeps it among the recent apps. With the icon off, the new instance
    /// turns into a menu-bar app while it launches and loses a front it was handed before that: it is waited for.
    public func openNewInstance() async throws(FileFailure) {
        let hasDockIcon = NSApp.activationPolicy() == .regular
        if hasDockIcon { showDockIcon(false) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        let instance: NSRunningApplication
        do {
            instance = try await NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        } catch {
            if hasDockIcon { showDockIcon(true) }
            throw FileFailure(systemError: error)
        }
        if !hasDockIcon { await finishLaunching(instance) }
        instance.activate(from: .current)
    }

    /// Waits until `instance` has launched — or has ended, or takes longer than anyone should wait for.
    private func finishLaunching(_ instance: NSRunningApplication) async {
        for _ in 0..<250 where !instance.isFinishedLaunching && !instance.isTerminated {
            try? await sleep(.milliseconds(20))
        }
    }

    public func quit() {
        NSApp.terminate(nil)
    }
}
