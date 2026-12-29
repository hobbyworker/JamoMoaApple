import Foundation

/// Why a settings file wasn't taken in. Nothing was changed.
public nonisolated enum SettingsTransferError: Error, Equatable, Sendable {
    /// The file couldn't be read.
    case unreadable(FileFailure)
    /// The file isn't a settings file — not a property list of settings.
    case notASettingsFile
}

/// What becomes of the stored portable settings when a settings file comes in — the Domain's choice
/// (``SettingsTransfer``), which the archive carries out.
public nonisolated enum SettingsImportMode: Sendable, Equatable {
    /// The file's settings replace the stored ones: those it leaves out go back to their defaults.
    case replace
    /// The file's settings are laid over the stored ones: those it leaves out stay as they are.
    case merge
}

/// Every setting at once: the settings file, and a reset.
///
/// **A settings file carries only what is portable to another Mac** — the app's options, its bars and row actions, its
/// language, Dock icon and appearance, the summon shortcuts, and what the build's extra panes name. The watched-folder
/// list stays out: its security-scoped bookmarks are machine-specific, and carried to another Mac they would only
/// become broken entries. So does view state — column widths, the chosen sort, which windows were open — which isn't
/// what "my settings" means.
///
/// **A reset clears every stored setting**, not a list of them: a list only means "all of them" until the next one is
/// added, and a reset that leaves settings behind isn't one. The watched folders go too — sparing them would leave the
/// app visibly un-reset, still watching.
public nonisolated protocol SettingsArchive: Sendable {
    /// Whether any portable setting the user changed is stored — with none, there is nothing to export. A record the
    /// app keeps for itself (``ItemList/isOwnRecord``) travels in a settings file, and alone is none.
    var hasPortableSettings: Bool { get }
    /// The filename extension a settings file takes — the form is the archive's.
    var fileExtension: String { get }
    /// The portable settings, as a settings file.
    func exportData() throws(FileFailure) -> Data
    /// Takes the file's portable settings, as `mode` says; nothing in the file that isn't portable is taken. Throws
    /// ``SettingsTransferError/notASettingsFile``, changing nothing, when `data` isn't a settings file.
    func importData(_ data: Data, mode: SettingsImportMode) throws(SettingsTransferError)
    /// Every stored setting removed — the app's first-run state.
    func removeAll()
}
