@testable import DataLayer
import Domain
import Foundation
import Testing

/// A launch the tests started keeps its settings and its log apart from the user's.
struct TestRunStorageTests {
    private func name(_ environment: [String: String]) -> String? {
        TestRunStorage.name(environment: environment, appIdentifier: "com.example.app")
    }

    @Test func onlyALaunchTheTestsStartedHasANameOfItsOwn() {
        #expect(name([:]) == nil)
        #expect(name(["PATH": "/usr/bin", "HOME": "/Users/someone"]) == nil)
        #expect(name(["XCTestBundlePath": "PlugIns/Tests.xctest"]) == "com.example.app.tests")
        #expect(name(["XCTestConfigurationFilePath": ""]) == "com.example.app.tests")
    }

    /// The settings start empty each time, in a domain of their own — the standard defaults don't get them.
    @Test func theSettingsStartEmptyAndApart() {
        let suite = "me.example.TestRunStorageTests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let key = SettingKeys.key(Setting.showsDockIcon)
        let before = UserDefaults.standard.object(forKey: key) as? Bool

        UserDefaultsPreferenceStore(TestRunStorage.emptiedSettings(suite)).set(false, for: .showsDockIcon)
        #expect(UserDefaults(suiteName: suite)?.object(forKey: key) as? Bool == false)
        #expect(UserDefaults.standard.object(forKey: key) as? Bool == before)

        #expect(UserDefaultsPreferenceStore(TestRunStorage.emptiedSettings(suite)).bool(.showsDockIcon) == nil)
    }

    /// A folder of the app's own is one of Application Support, by its name.
    @Test func aSupportFolderIsInApplicationSupport() throws {
        let folder = try #require(SupportFolder.named("Mine.tests"))

        #expect(folder.lastPathComponent == "Mine.tests")
        #expect(folder.hasDirectoryPath)
        #expect(folder.deletingLastPathComponent().standardizedFileURL
                == FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                    .standardizedFileURL)
    }

    @Test func onlyTheNamedFolderIsEmptied() throws {
        let support = try TemporaryFolder()
        for folder in ["Mine.tests", "Mine"] {
            let url = support.url.appending(path: folder, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data("line".utf8).write(to: url.appending(path: "log.jsonl"))
        }

        TestRunStorage.empty(support.url.appending(path: "Mine.tests", directoryHint: .isDirectory))
        TestRunStorage.empty(support.url.appending(path: "Never made", directoryHint: .isDirectory))

        #expect(try FileManager.default.contentsOfDirectory(atPath: support.url.path) == ["Mine"])
        #expect(FileManager.default.fileExists(atPath: support.url.appending(path: "Mine/log.jsonl").path))
    }
}
