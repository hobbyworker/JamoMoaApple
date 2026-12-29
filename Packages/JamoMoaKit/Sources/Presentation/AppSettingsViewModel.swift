import Domain
import Foundation
import Observation

/// The user's UI language. ``system`` follows the OS choice; the four specific cases match the app's bundled
/// localizations (ko/en/ja/vi).
public enum UILanguage: KeptChoice, Identifiable, Sendable {
    case system
    case en
    case ko
    case ja
    case vi

    public var id: Self { self }

    /// The language's code — what the bundle's localizations and the system's own list are named by.
    public var keptName: String {
        switch self {
        case .system: "system"
        case .en: "en"
        case .ko: "ko"
        case .ja: "ja"
        case .vi: "vi"
        }
    }

    /// The Domain's choice for this case.
    var choice: LanguageChoice {
        self == .system ? .followSystem : .language(keptName)
    }

    /// The case for a kept choice — ``system`` for a language this build doesn't offer.
    init(_ choice: LanguageChoice) {
        switch choice {
        case .followSystem: self = .system
        case .language(let code): self = UILanguage(keptName: code) ?? .system
        }
    }
}

/// A settings action that didn't go through — what the screen tells the user. When the system said why, its words come
/// along as the reason's text.
public enum SettingsProblem: Sendable, Equatable {
    /// The system didn't take the change to opening at login. The switch shows what the system still holds.
    case couldNotSetLoginItem(FailureReason)
    /// There is nothing to export: no setting was ever changed. No file is offered.
    case nothingToExport
    /// The settings couldn't be written to the file the user chose.
    case couldNotExport(FailureReason)
    /// The file the user chose to import couldn't be read. Nothing changed.
    case couldNotReadImport(FailureReason)
    /// The file the user chose to import isn't a settings file. Nothing changed.
    case notASettingsFile
    /// The fresh instance a relaunch needs couldn't be opened. This one keeps running; the change takes hold the next
    /// time the app starts.
    case couldNotRelaunch(FailureReason)
}

/// Settings ▸ General and ▸ UI, where they reach outside the screen: opening at login, the Dock icon, the app's
/// language, and export · import · reset of all settings. The screen shows panels, sheets and alerts; what is kept,
/// what comes in from a file and what the system is asked lives in the Domain's use cases.
@MainActor
@Observable
public final class AppSettingsViewModel {
    /// Whether the app opens at login — as the system last reported it.
    public private(set) var launchesAtLogin: Bool

    /// Dock icon (with the app menu bar) or the status item alone. The flip is immediate.
    public var showsDockIcon: Bool {
        didSet {
            guard showsDockIcon != oldValue else { return }
            interface.setShowsDockIcon(showsDockIcon)
        }
    }

    /// The language choice. The bundle's localizations are resolved once at launch, so a change takes hold after a
    /// relaunch — the screen offers one.
    public var language: UILanguage {
        didSet {
            guard language != oldValue else { return }
            interface.chooseLanguage(language.choice)
        }
    }

    /// An export, an import or a relaunch that didn't go through, for the screen to tell — `nil` when there is nothing
    /// to tell. Every failure is told; ``dismissProblem()`` clears it once the user has seen it.
    public private(set) var problem: SettingsProblem?

    /// Set by ``resetAllSettings()`` on its way to the relaunch: nothing may write the settings between the reset
    /// and the quit. Cleared when the relaunch doesn't go through — this instance keeps running, and keeps its state.
    private var isResetting = false

    /// While a new instance is being opened for a relaunch.
    private var isRelaunching = false

    /// Whether the screens may keep their state on the way out — the windows that were open. Not once a reset has
    /// begun: it just emptied the settings, and the quit-time snapshot would put keys straight back.
    public var keepsStateAtQuit: Bool {
        !isResetting
    }

    @ObservationIgnored private let interface: InterfaceSettings
    @ObservationIgnored private let loginItem: LaunchAtLogin
    @ObservationIgnored private let transfer: SettingsTransfer
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let rereadLists: @MainActor () -> Void

    /// - Parameters:
    ///   - timeZone: the user's, which an export's suggested name tells the time in — handed in, like the clock.
    ///   - sleep: the wait the reset's hold counts with — handed in, like the clock.
    ///   - rereadLists: takes the lists the app keeps whole — the bars, the row actions, the watched folders — over from
    ///     the store again. Called when the settings were replaced and the relaunch didn't go through: the next change
    ///     would keep the old list over the new one.
    public init(interface: InterfaceSettings, launchAtLogin: LaunchAtLogin, transfer: SettingsTransfer,
                now: @escaping @Sendable () -> Date, timeZone: TimeZone,
                sleep: @escaping @Sendable (Duration) async throws -> Void,
                rereadLists: @escaping @MainActor () -> Void) {
        self.interface = interface
        self.loginItem = launchAtLogin
        self.transfer = transfer
        self.now = now
        self.timeZone = timeZone
        self.sleep = sleep
        self.rereadLists = rereadLists
        launchesAtLogin = launchAtLogin.isOn
        showsDockIcon = interface.showsDockIcon
        language = UILanguage(interface.languageChoice)
    }

    /// Reads opening-at-login afresh — the user may have changed it in System Settings since.
    public func refreshLaunchesAtLogin() {
        launchesAtLogin = loginItem.isOn
    }

    /// Asks the system; when it refuses, the user is told why (``SettingsProblem/couldNotSetLoginItem(_:)``) and the
    /// switch shows what the system says is true.
    public func setLaunchesAtLogin(_ on: Bool) {
        do {
            try loginItem.set(on)
        } catch {
            problem = .couldNotSetLoginItem(FailureReason(error))
        }
        launchesAtLogin = loginItem.isOn
    }

    /// Applies the kept Dock-icon choice — at launch, before any window appears; otherwise the Info.plist's
    /// menu-bar-only default would always win until the switch was next touched.
    public func applyDockIcon() {
        interface.showDockIcon(showsDockIcon)
    }

    /// Whether an export can go on to ask for a file. With nothing to export there is no file to offer, and the user
    /// is told so (``SettingsProblem/nothingToExport``) — a button that did nothing would leave them guessing.
    public func beginExport() -> Bool {
        guard transfer.hasSettingsToExport else {
            problem = .nothingToExport
            return false
        }
        return true
    }

    /// The filename extension a settings file takes — what the save panel suggests and the open panel accepts.
    public var settingsFileExtension: String {
        transfer.fileExtension
    }

    /// The name the save panel suggests for an export — `<fileStem>-settings-<yyyyMMdd-HHmmss>.<extension>`, the
    /// moment it is made in the user's time zone: successive exports don't collide and sort by time.
    public func suggestedExportName(fileStem: String) -> String {
        SuggestedFileName.make(stem: fileStem, kind: "settings", at: now(), in: timeZone,
                               fileExtension: settingsFileExtension)
    }

    /// Writes the portable settings to a file the user chose. When that fails, the user is told why
    /// (``SettingsProblem/couldNotExport(_:)``).
    public func exportSettings(to url: URL) {
        do {
            try transfer.export(to: url)
        } catch {
            problem = .couldNotExport(FailureReason(error))
        }
    }

    /// Takes the settings from a file the user chose, then relaunches — live values are cached for the process's
    /// lifetime and wouldn't otherwise show the change. A file that can't be read, or isn't a settings file, changes
    /// nothing, and the user is told which.
    public func importSettings(from url: URL) {
        do {
            try transfer.importSettings(from: url)
        } catch {
            switch error {
            case .unreadable(let failure): problem = .couldNotReadImport(FailureReason(failure))
            case .notASettingsFile: problem = .notASettingsFile
            }
            return
        }
        relaunchWithReplacedSettings()
    }

    /// The user has seen the problem.
    public func dismissProblem() {
        problem = nil
    }

    /// The hold that confirms a reset: when it lasts to zero, `beforeReset` runs (the screen puts its confirmation
    /// away) and then ``resetAllSettings()``. A press let go of earlier resets nothing.
    public func resetHold(beforeReset: @escaping @MainActor () -> Void) -> ResetHold {
        ResetHold(sleep: sleep) { [weak self] in
            beforeReset()
            self?.resetAllSettings()
        }
    }

    /// Back to first-run state — every stored setting, the watched folders included — then a relaunch.
    public func resetAllSettings() {
        transfer.reset()
        isResetting = true
        relaunchWithReplacedSettings()
    }

    /// Relaunches for a change that only takes hold at launch — the language, an import, a reset: a fresh instance
    /// first, and this one quits once it is open. When it can't be opened this instance keeps running — quitting then
    /// would leave the user with no app at all — and the user is told (``SettingsProblem/couldNotRelaunch(_:)``); the
    /// change takes hold the next time the app starts.
    public func relaunch() {
        relaunch(orElse: {})
    }

    /// Relaunches after the settings were replaced beneath this instance. When it keeps running after all, it goes on
    /// from the settings as they are now.
    private func relaunchWithReplacedSettings() {
        relaunch { [self] in
            isResetting = false
            rereadLists()
        }
    }

    private func relaunch(orElse stay: @escaping @MainActor () -> Void) {
        // One at a time: asked again while the new instance is being opened, a second one would open too.
        guard !isRelaunching else { return }
        isRelaunching = true
        Task {
            do throws(FileFailure) {
                try await interface.openNewInstance()
            } catch {
                isRelaunching = false
                stay()
                problem = .couldNotRelaunch(FailureReason(error))
                return
            }
            interface.quit()
        }
    }
}
