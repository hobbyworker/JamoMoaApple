import Foundation

/// Builds the open-source-licenses sheet by composing the per-package markdown
/// files in `Resources/Licenses/`:
///
///   Licenses-KeyboardShortcuts.md
///
/// Whichever `Licenses-*.md` files are present in the *build's* bundle are
/// picked up and concatenated automatically — so a build that bundles more
/// packages adds their files from outside the repository and the sheet lists
/// them, with **no `#if` in code** and no duplicated common text. Adding a
/// package is just dropping a new `Licenses-<Name>.md` into the folder (the
/// synchronized group includes it); there's no parallel Swift registry to keep
/// in sync.
///
/// The framing intro paragraph is deliberately *not* a `Licenses.md` header
/// file here: JamoMoa localizes that one sentence, so it lives as a separate
/// `String(localized:)` `Text` in ``LicensesSheet`` above this markdown. The
/// license *bodies* themselves stay English-only (legal verbatim), which is
/// what these files carry. The header lookup below still tolerates a
/// `Licenses.md` if one is ever added.
enum Licenses {
    /// The composed markdown of every bundled license section. Returns a
    /// single-line placeholder rather than throwing — a missing bundle resource
    /// is a packaging bug, but failing the UI altogether would be worse than
    /// showing "couldn't load this content".
    static var markdown: String {
        let files = licenseFiles()
        let header = files.first { $0.deletingPathExtension().lastPathComponent == "Licenses" }
        let sections = files
            .filter { $0.lastPathComponent.hasPrefix("Licenses-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        let blocks = ([header].compactMap { $0 } + sections)
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return blocks.isEmpty
            ? String(localized: "The license texts aren't in this copy of the app.")
            : blocks.joined(separator: "\n\n---\n\n")
    }

    /// Every bundled `Licenses*.md`, whether the folder structure was preserved
    /// (`Licenses/` subdirectory) or flattened into `Resources/`.
    private static func licenseFiles() -> [URL] {
        var byName: [String: URL] = [:]
        for subdir in ["Licenses", nil] {
            for url in Bundle.main.urls(forResourcesWithExtension: "md", subdirectory: subdir) ?? [] {
                let name = url.lastPathComponent
                if name.hasPrefix("Licenses"), byName[name] == nil { byName[name] = url }
            }
        }
        return Array(byName.values)
    }
}
