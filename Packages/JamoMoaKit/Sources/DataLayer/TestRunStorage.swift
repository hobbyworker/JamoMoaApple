import Domain
import Foundation

/// Where a launch the tests started keeps what it remembers. The app that hosts the tests is the app itself — the same
/// bundle identifier, so the same container, the same defaults domain and the same log folder — and left to itself it
/// would read the user's settings, write over them and compose names in the user's watched folders. A test's launch
/// keeps them apart instead, emptied each time it starts. The composition root only picks these; the emptying is here.
public nonisolated enum TestRunStorage {
    /// The tests' own name for what the app keeps — its bundle identifier, then `.tests`: the defaults domain and the
    /// folder of a launch the tests started; `nil`, the app's own, when none did. XCTest starts the app as the host of
    /// its tests with variables of its own in the environment: `XCTestBundlePath`, the tests it brings, and
    /// `XCTestConfigurationFilePath` — either is enough.
    public static func name(environment: [String: String], appIdentifier: String) -> String? {
        ["XCTestBundlePath", "XCTestConfigurationFilePath"].contains { environment[$0] != nil }
            ? appIdentifier + ".tests" : nil
    }

    /// The settings kept in the domain `name`, emptied — each run starts as a first launch.
    public static func emptiedSettings(_ name: String) -> SettingsDomain {
        let settings = SettingsDomain.suite(name)
        settings.defaults.removePersistentDomain(forName: name)
        return settings
    }

    /// The folder `name` in Application Support, emptied — made again by whatever keeps something in it. `nil` when
    /// the support directory can't be resolved.
    public static func emptiedFolder(_ name: String) -> URL? {
        guard let folder = SupportFolder.named(name) else { return nil }
        empty(folder)
        return folder
    }

    /// Takes `folder` away with what is in it.
    static func empty(_ folder: URL) {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// A folder the app keeps files of its own in: one of Application Support — under the sandbox the app's own container.
/// The composition root names it; what keeps a file there is handed the folder.
public nonisolated enum SupportFolder {
    /// The folder `name` — `nil` when the support directory can't be resolved.
    public static func named(_ name: String) -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: name, directoryHint: .isDirectory)
    }
}

/// ``AppSystem`` for a launch the tests started. The tests' host has the user's app's identity, so its login item is the
/// user's: here it is kept while the app runs and never handed to the system. A relaunch opens nothing and nothing
/// quits — the tests run in this copy.
@MainActor
public final class TestRunAppSystem: AppSystem {
    /// For what touches only this process or the tests' settings — the Dock icon, the next launch's languages.
    private let app: MacAppSystem
    public private(set) var launchesAtLogin = false

    /// - Parameter settings: the tests' own.
    public init(appURL: URL, settings: SettingsDomain) {
        app = MacAppSystem(appURL: appURL, settings: settings, sleep: { _ in })
    }

    public func setLaunchesAtLogin(_ on: Bool) {
        launchesAtLogin = on
    }

    public func showDockIcon(_ shows: Bool) {
        app.showDockIcon(shows)
    }

    public func setPreferredLanguages(_ codes: [String]?) {
        app.setPreferredLanguages(codes)
    }

    public func openNewInstance() async throws(FileFailure) {}

    public func quit() {}
}

/// ``GlobalShortcuts`` for a launch the tests started — kept while the app runs and registered nowhere: the shortcut
/// library keeps its shortcuts in the standard defaults, which are the user's app's.
@MainActor
public final class TestRunGlobalShortcuts: GlobalShortcuts {
    private var chords: [SummonTarget: KeyChord] = [:]

    public init() {}

    public func chord(for target: SummonTarget) -> KeyChord? {
        chords[target]
    }

    public func setChord(_ chord: KeyChord?, for target: SummonTarget) {
        chords[target] = chord
    }

    public func onPress(_ target: SummonTarget, _ action: @escaping @MainActor () -> Void) {}
}
