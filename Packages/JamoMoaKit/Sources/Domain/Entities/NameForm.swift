import Foundation

/// A name in its composed or its decomposed form — the two conversions the app makes.
///
/// The standard forms (NFC, NFD) do more than put a character together or take it apart: some characters they replace
/// with another one, for good. A compatibility ideograph (U+FA19) becomes the unified one (U+795E), the ohm sign
/// (U+2126) the Greek omega — in both forms, so neither conversion brings the original back, and for an ideograph the
/// shape a person reads can change. Unicode lists these characters: the full composition exclusions, which NFC never
/// yields.
///
/// Here they stay exactly as they are and the rest of the name is converted around them. So composing and decomposing
/// only ever put characters together and take them apart, and each undoes the other: a decomposed name composed and
/// decomposed again is the name it was, scalar for scalar.
public nonisolated enum NameForm {
    /// `name` composed (NFC), the characters NFC never yields left as they are.
    public static func composed(_ name: String) -> String {
        converted(name) { $0.precomposedStringWithCanonicalMapping }
    }

    /// `name` decomposed (NFD), the same characters left as they are.
    public static func decomposed(_ name: String) -> String {
        converted(name) { $0.decomposedStringWithCanonicalMapping }
    }

    /// `standard` applied to each stretch between the kept characters. Every stretch comes out canonically equivalent
    /// to what went in, and so does the whole.
    private static func converted(_ name: String, _ standard: (String) -> String) -> String {
        guard name.unicodeScalars.contains(where: isKept) else { return standard(name) }
        var result = String.UnicodeScalarView()
        var stretch = String.UnicodeScalarView()
        for scalar in name.unicodeScalars {
            if isKept(scalar) {
                result.append(contentsOf: standard(String(stretch)).unicodeScalars)
                stretch = String.UnicodeScalarView()
                result.append(scalar)
            } else {
                stretch.append(scalar)
            }
        }
        result.append(contentsOf: standard(String(stretch)).unicodeScalars)
        return String(result)
    }

    /// A character NFC never yields. The first of them is U+0340, so nothing below is looked up.
    private static func isKept(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value >= 0x0340 && scalar.properties.isFullCompositionExclusion
    }
}
