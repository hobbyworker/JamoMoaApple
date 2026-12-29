import Foundation
@testable import Presentation
import Testing

/// A name on disk, as Finder shows it.
struct ShownNameTests {
    @Test func aColonOnDiskIsASlashInFinder() {
        #expect(ShownName.of("비율 16:9.txt") == "비율 16/9.txt")
        #expect(ShownName.of(":a::b:") == "/a//b/")
    }

    @Test func aNameWithoutOneIsLeftAsItIs() {
        for name in ["plain.txt", "비율 16-9.txt", "전각：콜론.txt", ""] {
            #expect(ShownName.of(name) == name)
        }
    }

    /// Only the `:` changes: the name's form is what the screens are about.
    @Test func theFormOfTheNameStays() {
        let decomposed = "비율 16:9.txt".decomposedStringWithCanonicalMapping
        let shown = "비율 16/9.txt".decomposedStringWithCanonicalMapping
        #expect(ShownName.of(decomposed).unicodeScalars.elementsEqual(shown.unicodeScalars))
    }

    /// A mark after a `:` makes the two one `Character`, and it is a `:` on disk all the same.
    @Test func aColonWithAMarkOnItIsOneToo() {
        #expect(ShownName.of("a:\u{0301}b").unicodeScalars.elementsEqual("a/\u{0301}b".unicodeScalars))
    }
}
