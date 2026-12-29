import AppIntents

/// Registers the four intents as App Shortcuts so they appear in the
/// Shortcuts app and Spotlight with zero user setup. (Finder Quick Action
/// registration is still the user's move: Shortcuts ▸ wrap the action in a
/// shortcut ▸ "Use as Quick Action" ▸ Finder.)
///
/// Every phrase must contain `\(.applicationName)` (AppIntents requirement);
/// ko/ja/vi phrase translations live in `Resources/AppShortcuts.xcstrings`,
/// keyed by these English phrases with the token kept verbatim.
struct JamoMoaShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ComposeFilesIntent(),
            phrases: ["Compose file names with \(.applicationName)"],
            shortTitle: "Compose Files",
            systemImageName: "arrow.triangle.merge"
        )
        AppShortcut(
            intent: DecomposeFilesIntent(),
            phrases: ["Decompose file names with \(.applicationName)"],
            shortTitle: "Decompose Files",
            systemImageName: "arrow.triangle.branch"
        )
        AppShortcut(
            intent: ComposeTextIntent(),
            phrases: ["Compose text with \(.applicationName)"],
            shortTitle: "Compose Text",
            systemImageName: "textformat"
        )
        AppShortcut(
            intent: DecomposeTextIntent(),
            phrases: ["Decompose text with \(.applicationName)"],
            shortTitle: "Decompose Text",
            systemImageName: "textformat.alt"
        )
    }
}
