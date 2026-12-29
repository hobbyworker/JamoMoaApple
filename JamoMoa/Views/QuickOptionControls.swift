import Presentation
import SwiftUI

/// The gray caption naming the Features section a quick option lives under
/// ("창", "파일 이름 복사" …). Deliberately *not* prefixed with the sub-tab
/// ("직접 변환 ›" / "자동 폴더 ›"): each bar only ever shows its own window's
/// options, so the prefix would repeat the same words on every row. Used by
/// the bar rows (hover-revealed unless pinned by **Always show sections**)
/// and by the customizer rows (always visible, under the title).
struct QuickOptionSectionLabel: View {
    let item: QuickOptionItem

    var body: some View {
        Text(item.sectionTitle)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// Renders a single catalog item as its real control. This is the one place
/// that maps ``QuickOptionItem`` → SwiftUI view, so the bar shows exactly the
/// control the user would see in Settings. `@Bindable viewModel` supplies the
/// bindings for the view-model-backed toggles; the two windows' "always on
/// top" flags are the screens' own state, each on its `@AppStorage` key —
/// same pattern as the log window's.
struct QuickOptionControl: View {
    let item: QuickOptionItem
    @Bindable var viewModel: ContentViewModel
    /// *This* window's row-action list — one per bar, so both the manual and
    /// watched cases render against whatever the host window passed.
    var rowActions: RowActionSelection

    @AppStorage(WatchedFoldersWindowOption.alwaysOnTopKey)
    private var watchedAlwaysOnTop = false

    @AppStorage(ManualConvertWindowOption.alwaysOnTopKey)
    private var alwaysOnTop = false

    var body: some View {
        switch item {
        case .addFolderContents:
            Toggle("Add folder contents too", isOn: $viewModel.addsFolderContentsRecursively)
                .help("When you add a folder, its files and subfolders are added to the list recursively. When off, only the folder itself is added.")
        case .alwaysOnTop:
            Toggle("Always on top", isOn: $alwaysOnTop)
                .help("Keeps this window above other apps' windows so nothing covers it.")
        case .composeName:
            Toggle("Compose name", isOn: $viewModel.copiesComposedName)
                .help("When on, always copies the composed (NFC) name. When off, copies the name as-is on disk (no transformation — NFD stays NFD, NFC stays NFC).")
        case .includeExtension:
            Toggle("Include extension", isOn: $viewModel.copiesExtension)
                .help("When on, copies a file's name with its extension. When off, copies only the stem. Folder names are unaffected.")
        case .rowActions, .watchedRowActions:
            // The one non-toggle option: a strip of chips, labeled like the
            // checkbox rows around it so it doesn't read as loose chrome.
            RowActionsEditor(selection: rowActions,
                             label: item.title,
                             copiesComposedName: viewModel.copiesComposedName)
        case .watchedAlwaysOnTop:
            Toggle("Always on top", isOn: $watchedAlwaysOnTop)
                .help("Keeps the Watched Folders window above other apps' windows so nothing covers it.")
        }
    }
}
