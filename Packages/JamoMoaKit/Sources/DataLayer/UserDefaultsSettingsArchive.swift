import Domain
import Foundation

/// ``SettingsArchive`` over the settings' persistent domain: a settings file is an XML property list of the portable
/// settings — this layer's own, ``SettingKeys/portableKeys`` and ``SettingKeys/portablePrefixes``, and those the
/// screens and the build's extra panes keep themselves, which the composition root names. A reset removes the whole
/// persistent domain.
public nonisolated struct UserDefaultsSettingsArchive: SettingsArchive {
    private let domain: SettingsDomain
    private let extraPortableKeys: Set<String>

    /// - Parameter extraPortableKeys: settings the screens keep themselves that travel too — named by the screens.
    public init(_ domain: SettingsDomain, extraPortableKeys: Set<String>) {
        self.domain = domain
        self.extraPortableKeys = extraPortableKeys
    }

    private func isPortable(_ key: String) -> Bool {
        SettingKeys.portableKeys.contains(key) || extraPortableKeys.contains(key)
            || SettingKeys.portablePrefixes.contains { key.hasPrefix($0) }
    }

    /// The portable settings that are stored.
    private var portableSettings: [String: PreferenceValue] {
        (domain.defaults.persistentDomain(forName: domain.domainName) ?? [:])
            .compactMapValues(PreferenceValue.init(propertyList:))
            .filter { isPortable($0.key) }
    }

    public var hasPortableSettings: Bool {
        portableSettings.keys.contains { !SettingKeys.ownRecordKeys.contains($0) }
    }

    /// An XML property list's.
    public var fileExtension: String {
        "plist"
    }

    public func exportData() throws(FileFailure) -> Data {
        do {
            return try PropertyListSerialization.data(fromPropertyList: portableSettings.mapValues(\.propertyList),
                                                      format: .xml, options: 0)
        } catch {
            throw FileFailure(systemError: error)
        }
    }

    public func importData(_ data: Data, mode: SettingsImportMode) throws(SettingsTransferError) {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                as? [String: Any] else {
            throw .notASettingsFile
        }
        // A property list that holds no setting of ours is some other file: replacing with it would only clear.
        let incoming = plist.filter { isPortable($0.key) }.compactMapValues(PreferenceValue.init(propertyList:))
        guard !incoming.isEmpty else { throw .notASettingsFile }
        let defaults = domain.defaults
        if mode == .replace {
            for key in portableSettings.keys {
                defaults.setPreferenceValue(nil, forKey: key)
            }
        }
        for (key, value) in incoming {
            defaults.setPreferenceValue(value, forKey: key)
        }
    }

    public func removeAll() {
        domain.defaults.removePersistentDomain(forName: domain.domainName)
    }
}
