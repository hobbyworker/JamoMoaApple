import Foundation

/// The shortcuts that bring a feature window forward from anywhere. None is set until the user records one — a
/// system-wide chord registered before the user asked for it is the fastest way to collide with someone else's habits.
@MainActor
public struct SummonShortcuts {
    private let shortcuts: GlobalShortcuts

    public init(shortcuts: GlobalShortcuts) {
        self.shortcuts = shortcuts
    }

    /// `nil` when none is set.
    public func chord(for target: SummonTarget) -> KeyChord? {
        shortcuts.chord(for: target)
    }

    /// Keeps the recorded chord — `nil` removes it — and it works at once.
    public func setChord(_ chord: KeyChord?, for target: SummonTarget) {
        shortcuts.setChord(chord, for: target)
    }

    /// Has `action` run whenever a target's shortcut is pressed.
    public func onPress(_ action: @escaping @MainActor (SummonTarget) -> Void) {
        for target in SummonTarget.allCases {
            shortcuts.onPress(target) { action(target) }
        }
    }
}
