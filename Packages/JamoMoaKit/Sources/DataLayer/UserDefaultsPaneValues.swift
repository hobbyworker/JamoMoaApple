import Foundation

/// What a settings pane from outside the repository remembers — a message the user rewrote, say — kept in the app's
/// settings under the keys the panes list. Only those open: any other key reads as missing and can't be changed, and
/// the app's own stay shut even when a pane lists one. The value is stored as it is, under the key as it is.
@MainActor
public final class UserDefaultsPaneValues {
    private let domain: SettingsDomain
    private let keys: Set<String>

    /// - Parameter keys: the ones the panes keep their values under.
    public init(_ domain: SettingsDomain, keys: Set<String>) {
        self.domain = domain
        self.keys = keys
    }

    /// nil: not set, of another kind, or not a key the panes may read.
    public func string(forKey key: String) -> String? {
        opens(key) ? domain.defaults.object(forKey: key) as? String : nil
    }

    public func setString(_ value: String, forKey key: String) {
        guard opens(key) else { return }
        domain.defaults.set(value, forKey: key)
    }

    public func bool(forKey key: String) -> Bool? {
        opens(key) ? domain.defaults.object(forKey: key) as? Bool : nil
    }

    public func setBool(_ value: Bool, forKey key: String) {
        guard opens(key) else { return }
        domain.defaults.set(value, forKey: key)
    }

    public func int(forKey key: String) -> Int? {
        opens(key) ? domain.defaults.object(forKey: key) as? Int : nil
    }

    public func setInt(_ value: Int, forKey key: String) {
        guard opens(key) else { return }
        domain.defaults.set(value, forKey: key)
    }

    public func removeValue(forKey key: String) {
        guard opens(key) else { return }
        domain.defaults.removeObject(forKey: key)
    }

    /// One the panes listed, and not one the app keeps itself.
    private func opens(_ key: String) -> Bool {
        keys.contains(key) && !SettingKeys.isAppsOwn(key)
    }
}
