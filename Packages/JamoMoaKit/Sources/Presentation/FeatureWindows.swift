import Domain
import Foundation
import Observation

/// A feature window the app brings forward on request. The screens know each one's scene.
public enum FeatureWindow: Sendable, CaseIterable {
    case manualConvert
    case watchedFolders

    init(_ target: SummonTarget) {
        switch target {
        case .manualConvert: self = .manualConvert
        case .watchedFolders: self = .watchedFolders
        }
    }

    var target: SummonTarget {
        switch self {
        case .manualConvert: .manualConvert
        case .watchedFolders: .watchedFolders
        }
    }
}

/// Which windows come up at launch. Whether a window was open at the last quit is the screens' own state — they keep it
/// and hand it in; what to do when nothing was kept (a fresh install, or the first launch after a reset) is decided here.
public enum LaunchWindows {
    /// Whether a feature window opens at launch, given whether it was open at the last quit — `nil` when nothing was
    /// kept. With nothing kept, the feature windows open: a first launch that shows only a menu bar icon hasn't
    /// introduced the app, and opening one without its peer reads as a bug. Only a window known to have been closed
    /// stays closed.
    public static func opens(wasOpen: Bool?) -> Bool {
        wasOpen ?? true
    }

    /// The developer log's window: only while developer mode is on — otherwise a window the user can no longer reach
    /// would come back — and only when it was open; with nothing kept it stays shut.
    public static func opensLog(wasOpen: Bool?, developerMode: Bool) -> Bool {
        developerMode && wasOpen == true
    }
}

/// Feature windows something outside the screens asked to open — a global shortcut, for a window that hasn't been
/// opened this session: there is no window to bring forward yet, and only a view can open a scene. The status item,
/// drawn from launch on, opens them.
@MainActor
@Observable
public final class WindowRequests {
    /// Oldest first.
    public private(set) var pending: [FeatureWindow] = []

    public init() {}

    public func open(_ window: FeatureWindow) {
        pending.append(window)
    }

    /// The waiting requests, oldest first — each handed over once.
    public func take() -> [FeatureWindow] {
        let taken = pending
        pending = []
        return taken
    }
}

/// A key with its modifiers, as a shortcut recorder shows it.
public nonisolated struct ShortcutChord: Sendable, Equatable {
    public let keyCode: Int
    public let modifiers: Int

    public init(keyCode: Int, modifiers: Int) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

/// The global shortcuts that bring a feature window forward: what Settings ▸ General's recorders show and set, and what
/// pressing one does. Read when asked, not ahead — the shortcuts' machinery starts with the first ``onPress(_:)``,
/// once launching has finished.
@MainActor
public final class SummonShortcutsViewModel {
    private let shortcuts: SummonShortcuts

    public init(shortcuts: SummonShortcuts) {
        self.shortcuts = shortcuts
    }

    /// `nil` when none is set.
    public func chord(for window: FeatureWindow) -> ShortcutChord? {
        shortcuts.chord(for: window.target).map { ShortcutChord(keyCode: $0.keyCode, modifiers: $0.modifiers) }
    }

    /// What the user recorded — `nil` clears it. It works at once.
    public func setChord(_ chord: ShortcutChord?, for window: FeatureWindow) {
        shortcuts.setChord(chord.map { KeyChord(keyCode: $0.keyCode, modifiers: $0.modifiers) }, for: window.target)
    }

    /// Has `action` run whenever a window's shortcut is pressed — called once, when launching has finished.
    public func onPress(_ action: @escaping @MainActor (FeatureWindow) -> Void) {
        shortcuts.onPress { action(FeatureWindow($0)) }
    }
}
