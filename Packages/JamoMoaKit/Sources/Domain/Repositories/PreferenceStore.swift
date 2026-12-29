import Foundation

/// A switch the app keeps between launches. Under what name, and in what form, it is kept is the data layer's.
public nonisolated enum Setting: Sendable, CaseIterable {
    // Settings ▸ Features ▸ Manual Convert
    case addsFolderContentsRecursively
    case copiesComposedName
    case copiesExtension
    // Settings ▸ Notifications
    case notificationsEnabled
    case notifiesServiceResults
    case notifiesWatchedFolderResults
    // Settings ▸ UI
    case showsDockIcon
    // Settings ▸ Developer
    case developerMode
}

/// An ordered list of ids the app keeps between launches — which of a catalog's items a window shows. The ids are the
/// catalog's own; this layer keeps them in order and reads nothing into them.
public nonisolated enum ItemList: Sendable, CaseIterable {
    /// The items the Manual Convert window's quick-options bar shows.
    case manualQuickOptions
    /// Every item that bar has offered so far — what tells an option added later from one the user removed.
    case manualQuickOptionsOffered
    /// The items the Watched Folders window's quick-options bar shows.
    case watchedQuickOptions
    case watchedQuickOptionsOffered
    /// The buttons the Manual Convert window's rows show.
    case manualRowActions
    /// The buttons the Watched Folders window's rows show.
    case watchedRowActions

    /// Whether the list is a record the app keeps for itself — written as a bar is first read, whatever the user does —
    /// and not something the user chose. Alone, such a record is no setting that was changed.
    public var isOwnRecord: Bool {
        switch self {
        case .manualQuickOptionsOffered, .watchedQuickOptionsOffered: true
        case .manualQuickOptions, .watchedQuickOptions, .manualRowActions, .watchedRowActions: false
        }
    }
}

/// The language the app's interface is in: the system's, or one the user chose in the app.
public nonisolated enum LanguageChoice: Sendable, Equatable {
    case followSystem
    /// A language code ("ko").
    case language(String)
}

/// The app's own settings, kept between launches.
public nonisolated protocol PreferenceStore: Sendable {
    /// `nil` when never set, or not kept as a switch.
    func bool(_ setting: Setting) -> Bool?
    func set(_ value: Bool, for setting: Setting)
    /// `nil` when never kept. What is kept but isn't a list of ids is a failure, not "never kept": a list is kept
    /// whole, so a default taken for it would be written over it.
    func ids(_ list: ItemList) throws(StoreFailure) -> [String]?
    func set(_ ids: [String], for list: ItemList)
    /// `nil` when the user never chose.
    func languageChoice() -> LanguageChoice?
    func setLanguageChoice(_ choice: LanguageChoice)
}
