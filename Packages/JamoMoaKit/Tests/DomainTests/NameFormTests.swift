import Domain
import Foundation
import Testing

/// Composing and decomposing a name: the characters the standard forms would replace for good stay as they are, and
/// the two conversions undo each other.
struct NameFormTests {
    private func scalars(_ text: String) -> [UInt32] {
        text.unicodeScalars.map(\.value)
    }

    /// Hangul, kana and Latin — what the app is for — convert exactly as the standard forms do.
    @Test(arguments: ["한글 문서.txt", "ガイド.txt", "Tiếng Việt.txt", "café.txt", "plain.txt", ""])
    func ordinaryNamesTakeTheStandardForms(_ name: String) {
        let decomposed = name.decomposedStringWithCanonicalMapping
        let composed = name.precomposedStringWithCanonicalMapping
        #expect(scalars(NameForm.composed(decomposed)) == scalars(composed))
        #expect(scalars(NameForm.decomposed(composed)) == scalars(decomposed))
    }

    /// A compatibility ideograph stays the character it is, in either direction, while the name around it converts.
    @Test func aCompatibilityIdeographStaysAsItIs() {
        let name = "\u{FA19}\u{30AB}\u{3099}.txt"                 // 神 (U+FA19) + カ + combining voiced mark
        #expect(scalars(NameForm.composed(name)) == scalars("\u{FA19}\u{30AC}.txt"))
        #expect(scalars(NameForm.decomposed("\u{FA19}\u{30AC}.txt")) == scalars(name))
        // The standard form replaces it, which is what is kept from happening.
        #expect(name.precomposedStringWithCanonicalMapping.unicodeScalars.first?.value == 0x795E)
    }

    /// The duplicate hanja of the Korean standard, the ohm and angstrom signs: left alone too.
    @Test(arguments: ["\u{F90A}", "\u{2126}", "\u{212B}", "\u{212A}", "\u{2F800}"])
    func theOtherReplacedCharactersStayToo(_ kept: String) {
        let hangul = "한".decomposedStringWithCanonicalMapping
        #expect(scalars(NameForm.composed(kept + hangul)) == scalars(kept + "한"))
        #expect(scalars(NameForm.decomposed(kept + "한")) == scalars(kept + hangul))
        #expect(scalars(NameForm.composed(kept)) == scalars(kept))
        #expect(scalars(NameForm.decomposed(kept)) == scalars(kept))
    }

    /// A decomposed name, composed and decomposed again, is the name it was — scalar for scalar.
    @Test(arguments: ["\u{FA19}戸ガイド 한글.txt", "\u{2126} café \u{F90A}.txt", "한글\u{FA19}\u{FA1B}가나.txt"])
    func composingThenDecomposingReturnsTheName(_ name: String) {
        let decomposed = NameForm.decomposed(name)
        #expect(scalars(NameForm.decomposed(NameForm.composed(decomposed))) == scalars(decomposed))
        let composed = NameForm.composed(name)
        #expect(scalars(NameForm.composed(NameForm.decomposed(composed))) == scalars(composed))
    }

    /// What comes out is the same text to the file system: canonically equivalent to what went in.
    @Test func theResultIsTheSameTextAsTheName() {
        let name = "\u{FA19}\u{30AB}\u{3099}\u{212B}\u{0301}한".decomposedStringWithCanonicalMapping
        #expect(NameForm.composed(name) == name)          // `String ==` is canonical equivalence
        #expect(NameForm.decomposed(name) == name)
    }
}
