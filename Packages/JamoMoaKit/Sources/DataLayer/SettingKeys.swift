import Domain
import Foundation

/// Where the app's settings are kept: the standard defaults, persisted in the domain named by the app's bundle
/// identifier — or a suite of its own, for a launch the tests started (``TestRunStorage``) and for the layer's tests.
///
/// Holds names rather than a `UserDefaults` instance, which isn't `Sendable`; every instance for one name reads and
/// writes the same store.
public nonisolated struct SettingsDomain: Sendable {
    let suiteName: String?
    let domainName: String

    /// The app's own settings.
    public static func app(bundleIdentifier: String) -> SettingsDomain {
        SettingsDomain(suiteName: nil, domainName: bundleIdentifier)
    }

    /// A suite's settings, persisted in the domain of the same name.
    static func suite(_ name: String) -> SettingsDomain {
        SettingsDomain(suiteName: name, domainName: name)
    }

    /// The settings' own defaults — also where the screens keep their view state (`@AppStorage`).
    public var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }
}

/// Every name the app's settings are kept under — one list, for the stores that read and write them and for the
/// settings file that carries them. The names are what earlier versions wrote: renaming one would drop a value the user
/// set.
nonisolated enum SettingKeys {
    static func key(_ setting: Setting) -> String {
        switch setting {
        case .addsFolderContentsRecursively: "option.addsFolderContentsRecursively"
        case .copiesComposedName: "option.copiesComposedName"
        case .copiesExtension: "option.copiesExtension"
        case .notificationsEnabled: "option.notificationsEnabled"
        case .notifiesServiceResults: "option.notifiesServiceResults"
        case .notifiesWatchedFolderResults: "option.notifiesWatchedFolderResults"
        case .showsDockIcon: "showsDockIcon"
        case .developerMode: "developerModeEnabled"
        }
    }

    static func key(_ list: ItemList) -> String {
        switch list {
        // The main window's bar predates the two-bar split; keeping its name keeps the user's curated bar.
        case .manualQuickOptions: "quickOptions.barItems"
        case .manualQuickOptionsOffered: "quickOptions.barItems.offered"
        case .watchedQuickOptions: "quickOptions.watchedBarItems"
        case .watchedQuickOptionsOffered: "quickOptions.watchedBarItems.offered"
        case .manualRowActions: "rowActions.manual"
        case .watchedRowActions: "rowActions.watched"
        }
    }

    /// The language choice — kept apart from ``appleLanguages``.
    static let language = "uiLanguageOverride"
    /// How ``LanguageChoice/followSystem`` is kept under ``language``.
    static let followSystem = "system"
    /// The system's own key for the languages the app runs in, read at launch.
    static let appleLanguages = "AppleLanguages"
    /// The watched-folder list, as JSON.
    static let watchedFolders = "watchedFolders"
    /// The shortcut library keeps each shortcut under this prefix and the shortcut's name.
    static let shortcutPrefix = "KeyboardShortcuts_"
    /// The summon shortcuts' names.
    static let summonManualConvert = "summonMainWindow"
    static let summonWatchedFolders = "summonWatchedFolders"

    /// The settings a settings file carries, besides the summon shortcuts under ``portablePrefixes``: every option (the
    /// Dock icon among them), the quick-options bars and row actions, and the language (the app's own choice and the
    /// system's key it writes). Only this layer's own names — a key the screens or the build's extra panes keep is
    /// theirs to name, and the composition root hands their lists over.
    static let portableKeys: Set<String> = Set(Setting.allCases.map { key($0) })
        .union(ItemList.allCases.map { key($0) })
        .union([language, appleLanguages])

    /// The portable keys the app writes for itself (``ItemList/isOwnRecord``), stored from the first launch on.
    static let ownRecordKeys: Set<String> = Set(ItemList.allCases.filter(\.isOwnRecord).map { key($0) })

    /// The namespace a settings file carries whole: the shortcut library's, which holds only the summon shortcuts.
    static let portablePrefixes = [shortcutPrefix]

    /// Whether the app keeps a setting under `key` itself — this layer's names and the shortcut library's. A pane from
    /// outside the repository never reads or writes one, even when it lists it.
    static func isAppsOwn(_ key: String) -> Bool {
        appsOwn.contains(key) || key.hasPrefix(shortcutPrefix)
    }

    private static let appsOwn: Set<String> = portableKeys.union([watchedFolders])
}
