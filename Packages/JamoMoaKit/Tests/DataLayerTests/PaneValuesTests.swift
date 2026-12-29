@testable import DataLayer
import Foundation
import Testing

/// A pane from outside the repository keeps its values in the app's settings under the keys it lists — and no other:
/// another key reads as missing and can't be changed, and the app's own stay shut even when listed. A value is stored
/// as it is, so what a pane kept in the defaults itself before reads back the same.
@MainActor
struct PaneValuesTests {
    private let suite = "JamoMoaKitTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    private func makeValues(_ keys: Set<String>) -> UserDefaultsPaneValues {
        UserDefaultsPaneValues(.suite(suite), keys: keys)
    }

    private func clean() {
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func aListedKeyReadsAndWritesTheDefaultsAsTheyAre() {
        defer { clean() }
        defaults.set("kept by the pane itself", forKey: "share.customMessage")
        let values = makeValues(["share.customMessage", "pane.flag", "pane.count"])

        #expect(values.string(forKey: "share.customMessage") == "kept by the pane itself")
        values.setString("", forKey: "share.customMessage")
        #expect(defaults.object(forKey: "share.customMessage") as? String == "")

        values.setBool(true, forKey: "pane.flag")
        values.setInt(3, forKey: "pane.count")
        #expect(values.bool(forKey: "pane.flag") == true)
        #expect(values.int(forKey: "pane.count") == 3)
        #expect(values.string(forKey: "pane.count") == nil)

        values.removeValue(forKey: "pane.flag")
        #expect(defaults.object(forKey: "pane.flag") == nil)
        #expect(values.bool(forKey: "pane.flag") == nil)
    }

    @Test func anUnlistedKeyIsShut() {
        defer { clean() }
        defaults.set("there", forKey: "other.key")
        let values = makeValues(["share.customMessage"])

        #expect(values.string(forKey: "other.key") == nil)
        values.setString("changed", forKey: "other.key")
        values.removeValue(forKey: "other.key")
        #expect(defaults.string(forKey: "other.key") == "there")
    }

    @Test func theAppsOwnKeysAreShutEvenWhenListed() {
        defer { clean() }
        let own = ["option.copiesExtension", "quickOptions.barItems", "uiLanguageOverride", "watchedFolders",
                   "KeyboardShortcuts_summonMainWindow"]
        for key in own { defaults.set("app", forKey: key) }
        let values = makeValues(Set(own))

        for key in own {
            #expect(values.string(forKey: key) == nil, "\(key)")
            values.setString("pane", forKey: key)
            values.removeValue(forKey: key)
            #expect(defaults.string(forKey: key) == "app", "\(key)")
        }
    }
}
