/// ⌘Q as the app takes it: the front window closes and the app keeps running in the menu bar — quitting is a click on a
/// Quit item, which shows no ⌘Q. Which key presses are ⌘Q is decided here, away from the keyboard events, so it is
/// tested without the app. The shell watches the keys, turns each into these values and closes the window.
public enum CommandQChord {
    /// The modifiers that make chords — the ones compared. Caps Lock, fn and the keypad flag are not among them: with
    /// Caps Lock on, ⌘Q is still ⌘Q.
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)
    }

    /// The Q key's position on an ANSI keyboard (`kVK_ANSI_Q`) — a frozen virtual key code, spelled out rather than
    /// importing Carbon for one number.
    public static let qKeyCode: UInt16 = 0x0C

    /// Exactly ⌘ — no ⇧, ⌥ or ⌃ along, so ⇧⌘Q, ⌥⌘Q and ⌃⌘Q stay whoever's they are — and Q.
    ///
    /// **The character decides; the key's position only steps in when the character can't be a Latin letter at all.**
    /// With a Korean input source the Q key reports `ㅂ`, not "q", so a character-only test would miss every ⌘Q this
    /// app's own users type. But on a Latin layout where the letter sits is what the shortcut means — macOS matches menu
    /// key equivalents by character, so a Dvorak user's ⌘Q is at Dvorak's q and matches on the character alone. Falling
    /// back on the position unconditionally would also claim the ANSI Q position, which types `'` on Dvorak. So the
    /// position counts only when the character isn't ASCII — an input source rewrote it: Korean, Russian, Greek.
    public static func matches(modifiers: Modifiers, typed: String, keyCode: UInt16) -> Bool {
        guard modifiers == [.command] else { return false }
        if typed.unicodeScalars.first?.isASCII != true { return keyCode == qKeyCode }
        return typed.lowercased() == "q"
    }
}
