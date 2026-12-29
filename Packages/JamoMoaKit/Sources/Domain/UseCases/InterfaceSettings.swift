import Foundation

/// How the app presents itself and starts: the Dock icon, the language — kept as the user's choice and handed to the
/// system for the next launch — and the two halves of the relaunch that a language change, an import or a reset needs.
@MainActor
public struct InterfaceSettings {
    private let store: PreferenceStore
    private let system: AppSystem

    public init(store: PreferenceStore, system: AppSystem) {
        self.store = store
        self.system = system
    }

    // MARK: - Dock

    /// Dock icon (with the app menu bar) or the status item alone. On until the user turns it off: with the status
    /// item alone, the app never owns the menu bar, and clicking any item there hands the front back to the app that
    /// does — whose windows then come up over this app's.
    public var showsDockIcon: Bool {
        store.bool(.showsDockIcon) ?? true
    }

    /// Keeps the choice and shows or hides the icon at once — no relaunch.
    public func setShowsDockIcon(_ shows: Bool) {
        store.set(shows, for: .showsDockIcon)
        system.showDockIcon(shows)
    }

    /// Shows or hides the icon without keeping anything — the kept choice, applied at launch.
    public func showDockIcon(_ shows: Bool) {
        system.showDockIcon(shows)
    }

    // MARK: - Language

    /// The language choice — the system's until the user picks one.
    public var languageChoice: LanguageChoice {
        store.languageChoice() ?? .followSystem
    }

    /// Keeps the choice, then has the system start the app in that language from its next launch on — in the system's
    /// own order for ``LanguageChoice/followSystem``. The choice is kept apart from what the system is told, which alone
    /// can't tell "chose Follow System" from "never chose".
    public func chooseLanguage(_ choice: LanguageChoice) {
        store.setLanguageChoice(choice)
        switch choice {
        case .followSystem: system.setPreferredLanguages(nil)
        case .language(let code): system.setPreferredLanguages([code])
        }
    }

    // MARK: - Relaunch

    /// Opens a fresh instance of the app — what reads a language, an import or a reset again. Throws when it couldn't
    /// be opened.
    public func openNewInstance() async throws(FileFailure) {
        try await system.openNewInstance()
    }

    /// Quits this instance.
    public func quit() {
        system.quit()
    }
}
