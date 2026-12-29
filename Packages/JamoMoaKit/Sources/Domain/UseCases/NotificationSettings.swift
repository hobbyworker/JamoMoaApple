import Foundation

/// The app's notifications, kept between launches: a master switch for all of them — independent of the system's
/// permission — and one switch per kind under it. Each is on until the user turns it off.
public nonisolated struct NotificationSettings: Sendable {
    private let store: PreferenceStore

    public init(store: PreferenceStore) {
        self.store = store
    }

    /// The master switch: off, nothing is ever handed to the system.
    public var isEnabled: Bool {
        get { store.bool(.notificationsEnabled) ?? true }
        nonmutating set { store.set(newValue, for: .notificationsEnabled) }
    }

    /// The Finder-service result banner.
    public var showsServiceResults: Bool {
        get { store.bool(.notifiesServiceResults) ?? true }
        nonmutating set { store.set(newValue, for: .notifiesServiceResults) }
    }

    /// The watched-folder auto-compose banner.
    public var showsWatchedFolderResults: Bool {
        get { store.bool(.notifiesWatchedFolderResults) ?? true }
        nonmutating set { store.set(newValue, for: .notifiesWatchedFolderResults) }
    }
}
