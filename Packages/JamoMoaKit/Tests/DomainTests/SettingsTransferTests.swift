import Domain
import Fakes
import Foundation
import Testing

/// Export · import · reset: the settings file goes to and comes from the place the user chose, a file that isn't one
/// changes nothing, and a reset clears the archive. Which settings travel is the archive's (`SettingsFileTests`).
struct SettingsTransferTests {
    private let file = URL(fileURLWithPath: "/exports/settings.plist")

    @Test func exportThenImportCarriesTheArchive() throws {
        let files = InMemoryUserFiles()
        try SettingsTransfer(archive: InMemorySettingsArchive(Data("mine".utf8)), files: files).export(to: file)

        let target = InMemorySettingsArchive(Data("theirs".utf8))
        try SettingsTransfer(archive: target, files: files).importSettings(from: file)

        #expect(target.stored == Data("mine".utf8))
    }

    /// A file's settings replace the stored ones — the import says so, the archive carries it out.
    @Test func anImportReplaces() throws {
        let files = InMemoryUserFiles()
        try SettingsTransfer(archive: InMemorySettingsArchive(Data("mine".utf8)), files: files).export(to: file)
        let target = InMemorySettingsArchive()

        try SettingsTransfer(archive: target, files: files).importSettings(from: file)

        #expect(target.importModes == [.replace])
    }

    @Test func theFileExtensionIsTheArchives() {
        #expect(SettingsTransfer(archive: InMemorySettingsArchive(), files: InMemoryUserFiles()).fileExtension
                == "settings")
    }

    @Test func nothingPortableMeansNothingToExport() {
        let files = InMemoryUserFiles()
        #expect(!SettingsTransfer(archive: InMemorySettingsArchive(), files: files).hasSettingsToExport)
        #expect(SettingsTransfer(archive: InMemorySettingsArchive(Data("x".utf8)), files: files).hasSettingsToExport)
    }

    @Test func aFileThatIsntSettingsChangesNothing() throws {
        let files = InMemoryUserFiles()
        try files.write(Data("not a plist".utf8), to: file)
        let archive = InMemorySettingsArchive(Data("mine".utf8))

        #expect(throws: SettingsTransferError.notASettingsFile) {
            try SettingsTransfer(archive: archive, files: files).importSettings(from: file)
        }
        #expect(archive.stored == Data("mine".utf8))
    }

    @Test func aMissingFileChangesNothing() {
        let archive = InMemorySettingsArchive(Data("mine".utf8))
        #expect(throws: SettingsTransferError.unreadable(.fake(.fileReadNoSuchFile))) {
            try SettingsTransfer(archive: archive, files: InMemoryUserFiles()).importSettings(from: file)
        }
        #expect(archive.stored == Data("mine".utf8))
    }

    @Test func resetClearsTheArchive() {
        let archive = InMemorySettingsArchive(Data("mine".utf8))
        SettingsTransfer(archive: archive, files: InMemoryUserFiles()).reset()
        #expect(archive.stored == nil)
        #expect(archive.removeAllCount == 1)
    }
}
