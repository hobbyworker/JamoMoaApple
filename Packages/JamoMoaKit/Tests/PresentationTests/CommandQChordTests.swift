import Presentation
import Testing

/// ⌘Q closes the front window only — which key presses are ⌘Q.
struct CommandQChordTests {
    /// Only the four chord modifiers count — anything wider would swallow ⌃⌘Q and ⌥⌘Q. The character comes first; the
    /// key's position counts **only when the character isn't ASCII** (a Korean input source's `ㅂ`, a Russian layout's
    /// `й`). The two Dvorak rows pin the other edge: on a Latin layout the character says where q is, so the ANSI Q
    /// position (`'` on Dvorak) is not ⌘Q. Every case carries its **real** key code — giving them all Q's would let
    /// ⌘W match by position and pass for the wrong reason.
    @Test
    func onlyPlainCommandQIsCommandQ() {
        let qKey = CommandQChord.qKeyCode
        let wKey: UInt16 = 0x0D            // kVK_ANSI_W
        let quoteKey: UInt16 = 0x27        // kVK_ANSI_Quote — where Dvorak puts q
        let cases: [(String, CommandQChord.Modifiers, String, UInt16, Bool)] = [
            ("⌘Q", .command, "q", qKey, true),
            ("⌘Q (uppercase)", .command, "Q", qKey, true),
            ("⌘Q (Korean input source — the character arrives as ㅂ)", .command, "ㅂ", qKey, true),
            ("⌘Q (Russian layout — the character arrives as й)", .command, "й", qKey, true),
            ("Dvorak — the key that types q", .command, "q", quoteKey, true),
            ("Dvorak — the ANSI Q position, which types '", .command, "'", qKey, false),
            ("⇧⌘Q", [.command, .shift], "q", qKey, false),
            ("⌥⌘Q", [.command, .option], "q", qKey, false),
            ("⌃⌘Q", [.command, .control], "q", qKey, false),
            ("⌘W", .command, "w", wKey, false),
            ("⌘ㅈ (Korean input source, the W key)", .command, "ㅈ", wKey, false),
            ("bare q", [], "q", qKey, false),
            ("bare ㅂ", [], "ㅂ", qKey, false),
        ]
        for (name, modifiers, typed, keyCode, expected) in cases {
            #expect(CommandQChord.matches(modifiers: modifiers, typed: typed, keyCode: keyCode) == expected, "\(name)")
        }
    }
}
