import Foundation

/// A window a global shortcut brings forward.
public nonisolated enum SummonTarget: Sendable, CaseIterable {
    case manualConvert
    case watchedFolders
}

/// A key with its modifiers, numbered the way the system's hotkey API numbers them.
public nonisolated struct KeyChord: Sendable, Equatable {
    public let keyCode: Int
    public let modifiers: Int

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// The app's global shortcuts: what each one is set to, kept between launches, and what pressing one does — from
/// anywhere, with the app in front or not.
@MainActor
public protocol GlobalShortcuts: AnyObject {
    /// `nil` when none is set.
    func chord(for target: SummonTarget) -> KeyChord?
    /// Keeps `chord` — `nil` removes it — and it works at once.
    func setChord(_ chord: KeyChord?, for target: SummonTarget)
    /// Calls `action` whenever the target's shortcut is pressed.
    func onPress(_ target: SummonTarget, _ action: @escaping @MainActor () -> Void)
}
