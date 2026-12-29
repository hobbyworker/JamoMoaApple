import Foundation

/// Export · import · reset of the app's settings — what travels and what a reset clears is ``SettingsArchive``'s
/// contract; this moves the settings file to and from the place the user chose, and decides how a file's settings meet
/// the stored ones.
public nonisolated struct SettingsTransfer: Sendable {
    private let archive: SettingsArchive
    private let files: UserFiles

    public init(archive: SettingsArchive, files: UserFiles) {
        self.archive = archive
        self.files = files
    }

    /// Whether there is anything to export.
    public var hasSettingsToExport: Bool {
        archive.hasPortableSettings
    }

    /// The filename extension a settings file takes.
    public var fileExtension: String {
        archive.fileExtension
    }

    /// Writes the portable settings to `url`.
    public func export(to url: URL) throws(FileFailure) {
        try files.write(try archive.exportData(), to: url)
    }

    /// Replaces the portable settings with those in the file at `url` — a setting the file leaves out goes back to its
    /// default rather than lingering, so the app ends up set as the file says. Throws, changing nothing, when the file
    /// can't be read or isn't a settings file.
    public func importSettings(from url: URL) throws(SettingsTransferError) {
        let data: Data
        do {
            data = try files.read(from: url)
        } catch {
            throw .unreadable(error)
        }
        try archive.importData(data, mode: .replace)
    }

    /// Every stored setting removed — the app's first-run state.
    public func reset() {
        archive.removeAll()
    }
}
