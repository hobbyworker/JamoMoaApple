import Foundation
@testable import Presentation
import Testing

/// A decomposed name spelled out so that its marks can be seen, each script in its own way.
struct NameDecompositionTests {
    private func decomposed(_ name: String) -> String { name.decomposedStringWithCanonicalMapping }

    /// Hangul: every conjoining jamo becomes the standalone letter — first, middle and last sounds alike.
    @Test func hangulIsSpelledOutInStandaloneJamo() throws {
        let result = try #require(NameDecomposition.of(decomposed("한글 값.txt")))

        #expect(result.spelledOut == "ㅎㅏㄴㄱㅡㄹ ㄱㅏㅄ.txt")
        #expect(result.script == .hangul)
        #expect(result.count == 9)
    }

    /// Kana: the voiced and semi-voiced marks stand beside the kana instead of on it.
    @Test func kanaMarksStandBesideTheKana() throws {
        let result = try #require(NameDecomposition.of(decomposed("がぱ.txt")))

        #expect(result.spelledOut == "か\u{309B}は\u{309C}.txt")
        #expect(result.script == .kana)
        #expect(result.count == 2)
    }

    /// Latin: each combining mark floats on a dotted circle of its own, in the order it is stored.
    @Test func latinMarksFloatOnDottedCircles() throws {
        let name = decomposed("Việt.txt")
        let result = try #require(NameDecomposition.of(name))
        let marks = name.unicodeScalars.filter { (0x0300...0x036F).contains($0.value) }.map(String.init)

        #expect(marks.count == 2)
        #expect(result.spelledOut == "Vie\u{25CC}\(marks[0])\u{25CC}\(marks[1])t.txt")
        #expect(result.script == .latinDiacritic)
        #expect(result.count == 2)
    }

    /// A name of several scripts is labelled by the one with the most marks — Hangul first, then kana, on a tie —
    /// and every mark is spelled out whichever script it is of.
    @Test func theScriptWithTheMostMarksNamesAMixedName() throws {
        let moreKana = try #require(NameDecomposition.of(decomposed("ががé")))
        #expect(moreKana.script == .kana && moreKana.count == 2)
        #expect(moreKana.spelledOut == "か\u{309B}か\u{309B}e\u{25CC}\u{0301}")

        let moreLatin = try #require(NameDecomposition.of(decomposed("がéé")))
        #expect(moreLatin.script == .latinDiacritic && moreLatin.count == 2)

        let tiedKanaLatin = try #require(NameDecomposition.of(decomposed("がé")))
        #expect(tiedKanaLatin.script == .kana && tiedKanaLatin.count == 1)

        let tiedWithHangul = try #require(NameDecomposition.of(decomposed("가がが")))
        #expect(tiedWithHangul.script == .hangul && tiedWithHangul.count == 2)
    }

    /// A name with nothing decomposed in it has nothing to spell out — a composed one, or plain letters.
    @Test(arguments: ["report.txt", "한글.txt", "が.txt", "Việt.txt"])
    func aNameWithNoDecomposedMarkHasNothingToShow(name: String) {
        #expect(NameDecomposition.of(name.precomposedStringWithCanonicalMapping) == nil)
    }
}
