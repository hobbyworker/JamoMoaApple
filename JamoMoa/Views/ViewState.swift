import Foundation

/// What the screens keep for themselves — view state no view model reads — that travels with a settings export. Every
/// such key is named here, beside the keys, and handed to the settings file by the composition root; whatever the
/// screens keep that isn't here stays on this Mac.
enum PortableViewState {
    /// The appearance (``AppearanceMode``), each window's "always on top" — the log window's too — and the
    /// quick-options bars' captions.
    static let keys: Set<String> = [
        AppearanceMode.userDefaultsKey,
        ManualConvertWindowOption.alwaysOnTopKey,
        WatchedFoldersWindowOption.alwaysOnTopKey,
        DeveloperModeKey.logWindowAlwaysOnTop,
        QuickOptionsBarDisplay.alwaysShowsSectionKey,
    ]
}

/// The quick-options bars' display taste, shared by both windows' bars and their customizer sheet — view state the
/// screens keep with `@AppStorage`.
enum QuickOptionsBarDisplay {
    /// Pins every bar row's section caption visible; off keeps it hover-only. A single *display* preference shared by
    /// both windows' bars, so it lives as plain `@AppStorage` at the views (auto-syncing across windows) rather than on
    /// the per-window selection instances — same key as an earlier version of this option, so a value stored by that
    /// version still applies.
    static let alwaysShowsSectionKey = "quickOptions.alwaysShowsSection"

    /// **On by default** (both windows): a bar row says what the option *does* but not which group it belongs to, and a
    /// caption you only meet by hovering is a caption most people never meet. Pinning it costs a line of muted text per
    /// row and answers "why is this here" without being asked.
    ///
    /// Declared once because **two views read this key** (the bar row and the customizer sheet) and `@AppStorage` takes
    /// its default per declaration — if the two disagreed, the caption's visibility would depend on which view read it
    /// first, with nothing to catch it.
    static let alwaysShowsSectionDefault = true
}
