@testable import DataLayer
import Domain
import Foundation
import Testing

/// The settings file: which settings travel, the bytes an export writes, what an import leaves, and a reset. The
/// expected bytes are what the app wrote before the file's form moved into this layer — the same stored settings, the
/// same file.
struct SettingsFileTests {
    private let suite = "JamoMoaKitTests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    /// What the screens and a build's extra pane name as their own state that travels — the appearance, the windows'
    /// always-on-top switches, the bars' sections, a pane's switches under a name of its own and under the app's
    /// namespace, and here a pane's keys of the other kinds a setting can be.
    private static let namedElsewhere: Set<String> = [
        "appearanceMode", "option.keepsWindowAlwaysOnTop", "option.watchedFolders.alwaysOnTop",
        "quickOptions.alwaysShowsSection", "PaneSwitch", "option.paneSwitch",
        "option.number", "option.fraction", "option.nested",
    ]

    private func makeArchive(naming extraKeys: Set<String> = namedElsewhere) -> UserDefaultsSettingsArchive {
        UserDefaultsSettingsArchive(.suite(suite), extraPortableKeys: extraKeys)
    }

    private func clean() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func store(_ values: [String: PreferenceValue]) {
        for (key, value) in values { defaults.set(value.propertyList, forKey: key) }
    }

    /// Every kind a setting can be, portable and not.
    private var stored: [String: PreferenceValue] {
        [
            "showsDockIcon": .bool(true),
            "appearanceMode": .string("dark"),
            "uiLanguageOverride": .string("ko"),
            "AppleLanguages": .array([.string("ko")]),
            "PaneSwitch": .bool(false),
            "option.copiesExtension": .bool(false),
            "option.keepsWindowAlwaysOnTop": .bool(true),
            "option.paneSwitch": .bool(false),
            "quickOptions.barItems": .array([.string("composeName"), .string("alwaysOnTop")]),
            "quickOptions.barItems.offered": .array([.string("addFolderContents")]),
            "quickOptions.alwaysShowsSection": .bool(false),
            "rowActions.manual": .array([.string("copyName")]),
            "KeyboardShortcuts_summonMainWindow": .string(#"{"carbonKeyCode":0,"carbonModifiers":256}"#),
            "developerModeEnabled": .bool(true),
            "watchedFolders": .data(Data("[]".utf8)),
            "windowOpen.jamomoa.main": .bool(true),
            "preferenceTab": .string("about"),
            "PaneLastShown": .date(Date(timeIntervalSince1970: 1_700_000_000)),
            "option.number": .int(42),
            "option.fraction": .double(0.25),
            "option.nested": .dictionary(["a": .int(1), "b": .array([.bool(true), .data(Data([7]))])]),
        ]
    }

    @Test func anExportIsTheFileEarlierBuildsWrote() throws {
        defer { clean() }
        store(stored)

        // Developer mode travels in every build — the file a Debug build wrote before.
        #expect(String(decoding: try makeArchive().exportData(), as: UTF8.self) == Self.earlierExport)
    }

    @Test func anImportLeavesWhatEarlierBuildsLeft() throws {
        defer { clean() }
        store([
            "option.addsFolderContentsRecursively": .bool(false),    // portable, absent from the file
            "table.sort.main": .data(Data([9])),                     // not portable: untouched
            "appearanceMode": .string("light"),                      // portable, replaced
        ])

        try makeArchive().importData(Data(Self.earlierExport.utf8), mode: .replace)

        let after = defaults.persistentDomain(forName: suite) ?? [:]
        let dump = try PropertyListSerialization.data(fromPropertyList: after, format: .xml, options: 0)
        #expect(String(decoding: dump, as: UTF8.self) == Self.earlierImportResult)
    }

    @Test func onlyPortableSettingsCount() {
        defer { clean() }
        store(["windowOpen.jamomoa.main": .bool(true), "watchedFolders": .data(Data([1]))])
        #expect(!makeArchive().hasPortableSettings)
        store(["showsDockIcon": .bool(true)])
        #expect(makeArchive().hasPortableSettings)
    }

    /// What each bar has offered is written as the bar is first read: a first launch stores it, with nothing changed.
    @Test func recordsTheAppKeepsForItselfAreNoSettingToExport() throws {
        defer { clean() }
        store([
            "quickOptions.barItems.offered": .array([.string("a")]),
            "quickOptions.watchedBarItems.offered": .array([.string("b")]),
        ])
        #expect(!makeArchive().hasPortableSettings)
        // They travel once there is a setting to carry: a file without them would bring removed options back.
        store(["quickOptions.barItems": .array([.string("a")])])
        #expect(makeArchive().hasPortableSettings)
        let file = try PropertyListSerialization.propertyList(from: makeArchive().exportData(), format: nil)
        #expect(Set((file as? [String: Any] ?? [:]).keys)
            == ["quickOptions.barItems", "quickOptions.barItems.offered", "quickOptions.watchedBarItems.offered"])
    }

    @Test func theTravellingKeysAreTheListedOnesAndPrefixes() throws {
        defer { clean() }
        let portable = ["showsDockIcon", "appearanceMode", "uiLanguageOverride", "AppleLanguages",
                        "PaneSwitch", "option.copiesExtension", "quickOptions.barItems",
                        "rowActions.manual", "KeyboardShortcuts_summonMainWindow", "developerModeEnabled"]
        let staying = ["watchedFolders", "table.columns.main", "windowOpen.jamomoa.main", "preferenceTab",
                       "PaneLastShown"]
        // A list for every key: `AppleLanguages` takes nothing else.
        for key in portable + staying { defaults.set(["x"], forKey: key) }

        let exported = try PropertyListSerialization.propertyList(from: makeArchive().exportData(), format: nil)
            as? [String: Any] ?? [:]
        #expect(Set(exported.keys) == Set(portable))
    }

    @Test func aFileThatIsntSettingsChangesNothing() {
        defer { clean() }
        store(["option.copiesExtension": .bool(false)])

        #expect(throws: SettingsTransferError.notASettingsFile) {
            try makeArchive().importData(Data("not a plist".utf8), mode: .replace)
        }
        #expect(defaults.object(forKey: "option.copiesExtension") as? Bool == false)
    }

    /// Some other app's property list is a dictionary too. Replacing with it would clear every setting and call
    /// that an import.
    @Test(arguments: [SettingsImportMode.replace, .merge])
    func aPropertyListWithNoSettingOfOursChangesNothing(mode: SettingsImportMode) throws {
        defer { clean() }
        store(["option.copiesExtension": .bool(false), "appearanceMode": .string("dark")])
        let foreign = try PropertyListSerialization.data(
            fromPropertyList: ["NSNavLastRootDirectory": "~/Documents", "watchedFolders": ["x"]],
            format: .xml, options: 0)

        #expect(throws: SettingsTransferError.notASettingsFile) {
            try makeArchive().importData(foreign, mode: mode)
        }
        #expect(defaults.object(forKey: "option.copiesExtension") as? Bool == false)
        #expect(defaults.string(forKey: "appearanceMode") == "dark")
    }

    @Test func aMergeLeavesWhatTheFileLeavesOut() throws {
        defer { clean() }
        store(["option.addsFolderContentsRecursively": .bool(false), "appearanceMode": .string("light")])

        try makeArchive().importData(Data(Self.earlierExport.utf8), mode: .merge)

        #expect(defaults.object(forKey: "option.addsFolderContentsRecursively") as? Bool == false)
        #expect(defaults.string(forKey: "appearanceMode") == "dark")
    }

    /// This layer's own names cover only its own settings: a key the screens or a pane keep travels when they name it,
    /// even under a namespace this layer also uses.
    @Test func aKeyKeptElsewhereTravelsOnlyWhenNamed() throws {
        defer { clean() }
        let elsewhere = ["option.keepsWindowAlwaysOnTop", "option.watchedFolders.alwaysOnTop",
                         "quickOptions.alwaysShowsSection", "option.paneSwitch"]
        for key in elsewhere { defaults.set(true, forKey: key) }
        defaults.set(true, forKey: "option.copiesExtension")

        let unnamed = try PropertyListSerialization.propertyList(
            from: makeArchive(naming: []).exportData(), format: nil) as? [String: Any] ?? [:]
        #expect(Set(unnamed.keys) == ["option.copiesExtension"])
        let named = try PropertyListSerialization.propertyList(
            from: makeArchive(naming: Set(elsewhere)).exportData(), format: nil) as? [String: Any] ?? [:]
        #expect(Set(named.keys) == Set(elsewhere + ["option.copiesExtension"]))
    }

    @Test func aSettingsFileIsAPropertyList() {
        #expect(makeArchive().fileExtension == "plist")
    }

    @Test func resetRemovesEverything() {
        defer { clean() }
        store(["option.copiesExtension": .bool(false), "watchedFolders": .data(Data([1])),
               "PaneLastShown": .date(Date(timeIntervalSince1970: 0))])
        makeArchive().removeAll()
        #expect((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
    }

    // The files an earlier build wrote for ``stored``.

    static let earlierExport = #"""
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AppleLanguages</key>
	<array>
		<string>ko</string>
	</array>
	<key>KeyboardShortcuts_summonMainWindow</key>
	<string>{"carbonKeyCode":0,"carbonModifiers":256}</string>
	<key>PaneSwitch</key>
	<false/>
	<key>appearanceMode</key>
	<string>dark</string>
	<key>developerModeEnabled</key>
	<true/>
	<key>option.copiesExtension</key>
	<false/>
	<key>option.fraction</key>
	<real>0.25</real>
	<key>option.keepsWindowAlwaysOnTop</key>
	<true/>
	<key>option.nested</key>
	<dict>
		<key>a</key>
		<integer>1</integer>
		<key>b</key>
		<array>
			<true/>
			<data>
			Bw==
			</data>
		</array>
	</dict>
	<key>option.number</key>
	<integer>42</integer>
	<key>option.paneSwitch</key>
	<false/>
	<key>quickOptions.alwaysShowsSection</key>
	<false/>
	<key>quickOptions.barItems</key>
	<array>
		<string>composeName</string>
		<string>alwaysOnTop</string>
	</array>
	<key>quickOptions.barItems.offered</key>
	<array>
		<string>addFolderContents</string>
	</array>
	<key>rowActions.manual</key>
	<array>
		<string>copyName</string>
	</array>
	<key>showsDockIcon</key>
	<true/>
	<key>uiLanguageOverride</key>
	<string>ko</string>
</dict>
</plist>

"""#
    static let earlierImportResult = #"""
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AppleLanguages</key>
	<array>
		<string>ko</string>
	</array>
	<key>KeyboardShortcuts_summonMainWindow</key>
	<string>{"carbonKeyCode":0,"carbonModifiers":256}</string>
	<key>PaneSwitch</key>
	<false/>
	<key>appearanceMode</key>
	<string>dark</string>
	<key>developerModeEnabled</key>
	<true/>
	<key>option.copiesExtension</key>
	<false/>
	<key>option.fraction</key>
	<real>0.25</real>
	<key>option.keepsWindowAlwaysOnTop</key>
	<true/>
	<key>option.nested</key>
	<dict>
		<key>a</key>
		<integer>1</integer>
		<key>b</key>
		<array>
			<true/>
			<data>
			Bw==
			</data>
		</array>
	</dict>
	<key>option.number</key>
	<integer>42</integer>
	<key>option.paneSwitch</key>
	<false/>
	<key>quickOptions.alwaysShowsSection</key>
	<false/>
	<key>quickOptions.barItems</key>
	<array>
		<string>composeName</string>
		<string>alwaysOnTop</string>
	</array>
	<key>quickOptions.barItems.offered</key>
	<array>
		<string>addFolderContents</string>
	</array>
	<key>rowActions.manual</key>
	<array>
		<string>copyName</string>
	</array>
	<key>showsDockIcon</key>
	<true/>
	<key>table.sort.main</key>
	<data>
	CQ==
	</data>
	<key>uiLanguageOverride</key>
	<string>ko</string>
</dict>
</plist>

"""#
}
