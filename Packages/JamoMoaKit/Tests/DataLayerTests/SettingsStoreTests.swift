@testable import DataLayer
import Domain
import Foundation
import Testing

/// The settings as `UserDefaults` keeps them — under the names and in the form earlier builds wrote — and the
/// watched-folder list inside them.
struct SettingsStoreTests {
    private let suite = "JamoMoaKitTests.\(UUID().uuidString)"

    private var domain: SettingsDomain { .suite(suite) }
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    private func clean() {
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func switchesListsAndTheLanguageKeepTheirNames() throws {
        defer { clean() }
        let store = UserDefaultsPreferenceStore(domain)

        store.set(false, for: .copiesExtension)
        store.set(true, for: .showsDockIcon)
        store.set(false, for: .notifiesWatchedFolderResults)
        store.set(["composeName", "alwaysOnTop"], for: .manualQuickOptions)
        store.set(["copyName"], for: .watchedRowActions)
        store.setLanguageChoice(.language("ko"))

        #expect(defaults.object(forKey: "option.copiesExtension") as? Bool == false)
        #expect(defaults.object(forKey: "showsDockIcon") as? Bool == true)
        #expect(defaults.object(forKey: "option.notifiesWatchedFolderResults") as? Bool == false)
        #expect(defaults.stringArray(forKey: "quickOptions.barItems") == ["composeName", "alwaysOnTop"])
        #expect(defaults.stringArray(forKey: "rowActions.watched") == ["copyName"])
        #expect(defaults.string(forKey: "uiLanguageOverride") == "ko")

        #expect(store.bool(.copiesExtension) == false)
        #expect(store.bool(.addsFolderContentsRecursively) == nil)
        #expect(try store.ids(.manualQuickOptions) == ["composeName", "alwaysOnTop"])
        #expect(try store.ids(.watchedQuickOptions) == nil)
        #expect(store.languageChoice() == .language("ko"))

        store.setLanguageChoice(.followSystem)
        #expect(defaults.string(forKey: "uiLanguageOverride") == "system")
        #expect(store.languageChoice() == .followSystem)
    }

    @Test func everyNameIsTheOneEarlierBuildsWrote() {
        defer { clean() }
        let store = UserDefaultsPreferenceStore(domain)
        let switches: [(Setting, String)] = [
            (.addsFolderContentsRecursively, "option.addsFolderContentsRecursively"),
            (.copiesComposedName, "option.copiesComposedName"),
            (.copiesExtension, "option.copiesExtension"),
            (.notificationsEnabled, "option.notificationsEnabled"),
            (.notifiesServiceResults, "option.notifiesServiceResults"),
            (.notifiesWatchedFolderResults, "option.notifiesWatchedFolderResults"),
            (.showsDockIcon, "showsDockIcon"),
            (.developerMode, "developerModeEnabled"),
        ]
        #expect(switches.count == Setting.allCases.count)
        for (setting, key) in switches {
            store.set(true, for: setting)
            #expect(defaults.object(forKey: key) as? Bool == true, "\(key)")
        }
        let lists: [(ItemList, String)] = [
            (.manualQuickOptions, "quickOptions.barItems"),
            (.manualQuickOptionsOffered, "quickOptions.barItems.offered"),
            (.watchedQuickOptions, "quickOptions.watchedBarItems"),
            (.watchedQuickOptionsOffered, "quickOptions.watchedBarItems.offered"),
            (.manualRowActions, "rowActions.manual"),
            (.watchedRowActions, "rowActions.watched"),
        ]
        #expect(lists.count == ItemList.allCases.count)
        for (list, key) in lists {
            store.set(["x"], for: list)
            #expect(defaults.stringArray(forKey: key) == ["x"], "\(key)")
        }
    }

    @Test func aSwitchReadsWholeZeroAndOneTooAndNothingElse() {
        defer { clean() }
        defaults.set(1, forKey: "option.copiesExtension")
        defaults.set(0, forKey: "option.copiesComposedName")
        defaults.set(2, forKey: "option.addsFolderContentsRecursively")
        defaults.set("yes", forKey: "showsDockIcon")
        defaults.set([1], forKey: "quickOptions.barItems")
        defaults.set(3, forKey: "uiLanguageOverride")
        let store = UserDefaultsPreferenceStore(domain)

        #expect(store.bool(.copiesExtension) == true)
        #expect(store.bool(.copiesComposedName) == false)
        #expect(store.bool(.addsFolderContentsRecursively) == nil)
        #expect(store.bool(.showsDockIcon) == nil)
        #expect(store.languageChoice() == nil)
    }

    /// A kept list of ids that isn't one — a list of something else, a value of another kind — is a failure, never
    /// "never kept": a list is kept whole, and a default taken for it would be written over it.
    @Test func aListOfIdsThatCantBeReadIsAFailureNotAnUnsetOne() throws {
        defer { clean() }
        let store = UserDefaultsPreferenceStore(domain)
        #expect(try store.ids(.manualQuickOptions) == nil)
        for stored: Any in [[1], ["a", 2] as [Any], "composeName", Data([1])] {
            defaults.set(stored, forKey: "quickOptions.barItems")
            #expect(throws: StoreFailure.unreadable) { try store.ids(.manualQuickOptions) }
        }
        defaults.set([String](), forKey: "quickOptions.barItems")
        #expect(try store.ids(.manualQuickOptions) == [])
    }

    @Test func theWatchedFolderListReadsWhatEarlierBuildsWrote() throws {
        defer { clean() }
        let id = UUID()
        // The JSON shape the list has always been kept in.
        let stored = """
        [{"id":"\(id.uuidString)","bookmarkData":"AQID","isEnabled":true,\
        "recursesIntoSubfolders":false,"lastKnownPath":"/watch/inbox"}]
        """
        defaults.set(Data(stored.utf8), forKey: "watchedFolders")

        let folders = try PreferenceWatchedFolderStore(domain).load()

        #expect(folders == [WatchedFolder(id: id, bookmarkData: Data([1, 2, 3]), isEnabled: true,
                                          recursesIntoSubfolders: false, lastKnownPath: "/watch/inbox")])
    }

    /// The JSON an earlier build wrote for the same two folders, read back as JSON — the encoder writes an object's
    /// keys in no fixed order, so the bytes differ from one write to the next, before and after alike.
    @Test func theWatchedFolderListIsWrittenAsEarlierBuildsWroteIt() throws {
        defer { clean() }
        let nfdPath = "/watch/" + "한글 폴더".decomposedStringWithCanonicalMapping
        let folders = [
            WatchedFolder(id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
                          bookmarkData: Data([0, 1, 2, 250, 251, 252]), isEnabled: true,
                          recursesIntoSubfolders: false, lastKnownPath: "/watch/inbox"),
            WatchedFolder(id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!,
                          bookmarkData: Data("bookmark".utf8), isEnabled: false,
                          recursesIntoSubfolders: true, lastKnownPath: nfdPath),
        ]
        let earlier = """
        [{"recursesIntoSubfolders":false,"lastKnownPath":"\\/watch\\/inbox","bookmarkData":"AAEC+vv8","isEnabled":true,\
        "id":"11111111-2222-3333-4444-555555555555"},{"lastKnownPath":"\(nfdPath.replacingOccurrences(of: "/", with: "\\/"))",\
        "bookmarkData":"Ym9va21hcms=","isEnabled":false,"id":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",\
        "recursesIntoSubfolders":true}]
        """

        PreferenceWatchedFolderStore(domain).save(folders)

        let written = try #require(defaults.data(forKey: "watchedFolders"))
        let text = try #require(String(data: written, encoding: .utf8))
        #expect(text.contains(#"\/watch\/inbox"#))                   // slashes escaped, as before
        let now = try JSONSerialization.jsonObject(with: written) as? NSArray
        let then = try JSONSerialization.jsonObject(with: Data(earlier.utf8)) as? NSArray
        #expect(now == then)
        #expect(try PreferenceWatchedFolderStore(domain).load() == folders)
    }

    @Test func noListMeansAnEmptyOne() throws {
        defer { clean() }
        #expect(try PreferenceWatchedFolderStore(domain).load().isEmpty)
    }

    /// A list that is there but can't be read is a failure, never an empty list — the list is saved whole, and an
    /// empty one would be written over it. Another build's form (a field under another name), damaged bytes, and a
    /// value of another kind alike.
    @Test func aListThatCantBeReadIsAFailureNotAnEmptyList() {
        defer { clean() }
        let otherForm = """
        [{"id":"\(UUID().uuidString)","bookmark":"AQID","isEnabled":true,\
        "recursesIntoSubfolders":false,"lastKnownPath":"/watch/inbox"}]
        """
        for stored: Any in [Data(otherForm.utf8), Data("not json".utf8), "a string"] {
            defaults.set(stored, forKey: "watchedFolders")
            #expect(throws: StoreFailure.unreadable) { try PreferenceWatchedFolderStore(domain).load() }
            #expect(PreferenceWatchedFolderStore(domain).unreadableCount() == 0)
        }
    }

    /// One record of the list can't be read — another form, or not a record at all — and the rest can: the list is
    /// read without it, it is counted, and a save keeps it as it was written, after the folders saved.
    @Test func aRecordThatCantBeReadIsLeftOutCountedAndKept() throws {
        defer { clean() }
        let id = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
        let stored = """
        [{"id":"AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE","bookmark":"AQID","isEnabled":true,"lastKnownPath":"/watch/other"},        {"id":"\(id.uuidString)","bookmarkData":"AQID","isEnabled":true,"recursesIntoSubfolders":false,        "lastKnownPath":"/watch/inbox"},7]
        """
        defaults.set(Data(stored.utf8), forKey: "watchedFolders")
        let store = PreferenceWatchedFolderStore(domain)
        let inbox = WatchedFolder(id: id, bookmarkData: Data([1, 2, 3]), isEnabled: true,
                                  recursesIntoSubfolders: false, lastKnownPath: "/watch/inbox")

        #expect(try store.load() == [inbox])
        #expect(store.unreadableCount() == 2)

        var changed = inbox
        changed.isEnabled = false
        store.save([changed])

        #expect(try store.load() == [changed])
        #expect(store.unreadableCount() == 2)
        let written = try #require(defaults.data(forKey: "watchedFolders"))
        let records = try #require(try JSONSerialization.jsonObject(with: written) as? [Any])
        #expect(records.count == 3)
        #expect((records[1] as? NSDictionary) == ["id": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE", "bookmark": "AQID",
                                                 "isEnabled": true, "lastKnownPath": "/watch/other"])
        #expect((records[2] as? NSNumber) == 7)
    }
}
