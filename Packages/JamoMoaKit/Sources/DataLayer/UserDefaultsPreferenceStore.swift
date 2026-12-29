import Domain
import Foundation

/// ``PreferenceStore`` backed by `UserDefaults`, under the names in ``SettingKeys``. Reads see every domain the defaults
/// search (an argument or a registered default included).
public nonisolated struct UserDefaultsPreferenceStore: PreferenceStore {
    private let domain: SettingsDomain

    public init(_ domain: SettingsDomain) {
        self.domain = domain
    }

    public func bool(_ setting: Setting) -> Bool? {
        domain.defaults.preferenceValue(forKey: SettingKeys.key(setting))?.bool
    }

    public func set(_ value: Bool, for setting: Setting) {
        domain.defaults.setPreferenceValue(.bool(value), forKey: SettingKeys.key(setting))
    }

    /// Nothing under the key is "never kept". A value there that isn't a list of strings is
    /// ``StoreFailure/unreadable``.
    public func ids(_ list: ItemList) throws(StoreFailure) -> [String]? {
        guard let value = domain.defaults.preferenceValue(forKey: SettingKeys.key(list)) else { return nil }
        guard let ids = value.strings else { throw .unreadable }
        return ids
    }

    public func set(_ ids: [String], for list: ItemList) {
        domain.defaults.setPreferenceValue(.array(ids.map(PreferenceValue.string)), forKey: SettingKeys.key(list))
    }

    public func languageChoice() -> LanguageChoice? {
        guard case .string(let raw) = domain.defaults.preferenceValue(forKey: SettingKeys.language) else { return nil }
        return raw == SettingKeys.followSystem ? .followSystem : .language(raw)
    }

    public func setLanguageChoice(_ choice: LanguageChoice) {
        let raw = switch choice {
        case .followSystem: SettingKeys.followSystem
        case .language(let code): code
        }
        domain.defaults.setPreferenceValue(.string(raw), forKey: SettingKeys.language)
    }
}
