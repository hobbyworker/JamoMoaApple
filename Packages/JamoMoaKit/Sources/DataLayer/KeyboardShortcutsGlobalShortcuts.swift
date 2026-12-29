import Domain
import KeyboardShortcuts

/// ``GlobalShortcuts`` on the KeyboardShortcuts package — a thin wrapper around the Carbon `RegisterEventHotKey` API,
/// not `CGEventTap`: the system dispatches only the registered combination, which is sandbox-safe and needs no
/// entitlement on either build. The package keeps each shortcut in the standard defaults under
/// ``SettingKeys/shortcutPrefix`` and the name below, and registers it again whenever it is set.
@MainActor
public final class KeyboardShortcutsGlobalShortcuts: GlobalShortcuts {
    public init() {}

    public func chord(for target: SummonTarget) -> KeyChord? {
        KeyboardShortcuts.getShortcut(for: Self.name(target))
            .map { KeyChord(keyCode: $0.carbonKeyCode, modifiers: $0.carbonModifiers) }
    }

    public func setChord(_ chord: KeyChord?, for target: SummonTarget) {
        let shortcut = chord.map { KeyboardShortcuts.Shortcut(carbonKeyCode: $0.keyCode, carbonModifiers: $0.modifiers) }
        KeyboardShortcuts.setShortcut(shortcut, for: Self.name(target))
    }

    public func onPress(_ target: SummonTarget, _ action: @escaping @MainActor () -> Void) {
        KeyboardShortcuts.onKeyDown(for: Self.name(target)) { action() }
    }

    private static func name(_ target: SummonTarget) -> KeyboardShortcuts.Name {
        switch target {
        case .manualConvert: manualConvert
        case .watchedFolders: watchedFolders
        }
    }

    /// The names the shortcuts are kept under, made once. Neither has a default combination. Making a name starts the
    /// package's hotkey handling, so nothing here is touched before the first ``onPress(_:_:)`` — which the app makes
    /// once launching has finished, with the run loop up.
    private static let manualConvert = KeyboardShortcuts.Name(SettingKeys.summonManualConvert)
    private static let watchedFolders = KeyboardShortcuts.Name(SettingKeys.summonWatchedFolders)
}
