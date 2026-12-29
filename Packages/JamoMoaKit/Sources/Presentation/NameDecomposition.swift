import Foundation

/// Spells a decomposed (NFD) name out into visible standalone marks, so the user
/// can actually *see* what "decomposed" means — NFD and NFC almost always render
/// identically, so the filename text alone tells them nothing.
///
/// The breakage looks different per script, so each script gets its own visible
/// form:
/// - **Hangul** — conjoining jamo (U+1100…U+11FF) become standalone
///   compatibility jamo: NFD `한글` → `ㅎㅏㄴㄱㅡㄹ`.
/// - **Kana** — the combining (semi-)voiced sound marks U+3099/U+309A become
///   their spacing forms U+309B/U+309C, so the mark sits beside the kana
///   instead of stacking onto it: NFD `が` → `か゛`.
/// - **Latin (Vietnamese etc.)** — combining diacritical marks each get a dotted
///   circle (U+25CC) prefixed, so every mark floats as its own glyph:
///   NFD `ế` → `e◌̂◌́`.
///
/// Detection and conversion themselves are script-agnostic (see
/// ``NormalizationItem`` — plain NFC comparison); this type only drives how the
/// difference is *shown*.
public enum NameDecomposition {
    /// Which script's decomposition the name primarily exhibits — drives the
    /// wording of the UI subtitle.
    public enum Script {
        case hangul
        case kana
        case latinDiacritic
    }

    public struct Result {
        /// The name with decomposed marks spelled out as visible standalone glyphs.
        public let spelledOut: String
        /// How many decomposed marks of ``script`` the name was broken into.
        public let count: Int
        /// The script whose decomposition dominates the name.
        public let script: Script
    }

    /// `nil` when the name contains no decomposed marks worth showing.
    static func of(_ name: String) -> Result? {
        let scalars = Array(name.unicodeScalars)

        var hangulCount = 0, kanaCount = 0, latinCount = 0
        for scalar in scalars {
            switch category(of: scalar) {
            case .conjoiningJamo: hangulCount += 1
            case .kanaVoicedMark: kanaCount += 1
            case .latinCombiningMark: latinCount += 1
            case .other: break
            }
        }
        guard hangulCount + kanaCount + latinCount > 0 else { return nil }

        // A filename is almost always single-script; on the rare mix, the most
        // frequent decomposed mark wins the label (ties: Hangul → Kana → Latin).
        let script: Script
        let count: Int
        if hangulCount >= kanaCount && hangulCount >= latinCount {
            (script, count) = (.hangul, hangulCount)
        } else if kanaCount >= latinCount {
            (script, count) = (.kana, kanaCount)
        } else {
            (script, count) = (.latinDiacritic, latinCount)
        }

        // The spelled-out form still makes *every* decomposed mark visible,
        // whichever script it belongs to.
        var spelled: [Unicode.Scalar] = []
        spelled.reserveCapacity(scalars.count)
        for scalar in scalars {
            switch category(of: scalar) {
            case .conjoiningJamo:
                spelled.append(standaloneJamo(scalar))
            case .kanaVoicedMark:
                spelled.append(spacingKanaMark(scalar))
            case .latinCombiningMark:
                spelled.append(dottedCircle)
                spelled.append(scalar)
            case .other:
                spelled.append(scalar)
            }
        }
        return Result(
            spelledOut: String(String.UnicodeScalarView(spelled)),
            count: count,
            script: script
        )
    }

    // MARK: - Classification

    private enum Category {
        case conjoiningJamo
        case kanaVoicedMark
        case latinCombiningMark
        case other
    }

    private static func category(of scalar: Unicode.Scalar) -> Category {
        switch scalar.value {
        case 0x1100...0x11FF:
            return .conjoiningJamo
        case 0x3099, 0x309A:
            return .kanaVoicedMark
        // Combining Diacritical Marks block — covers every mark Vietnamese NFD
        // splits off: tone marks, circumflex, breve, horn, dot below, …
        case 0x0300...0x036F:
            return .latinCombiningMark
        default:
            return .other
        }
    }

    // MARK: - Hangul

    /// Maps a conjoining jamo (designed to combine, renders oddly on its own) to
    /// its "compatibility jamo" equivalent, which renders as a normal standalone
    /// letter. Anything outside the conjoining ranges is returned unchanged.
    private static func standaloneJamo(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        switch Int(scalar.value) {
        case 0x1100...0x1112: return choseong[Int(scalar.value) - 0x1100]
        case 0x1161...0x1175: return jungseong[Int(scalar.value) - 0x1161]
        case 0x11A8...0x11C2: return jongseong[Int(scalar.value) - 0x11A8]
        default: return scalar
        }
    }

    // Conjoining jamo occupy contiguous ranges, so a plain offset lookup into
    // these compatibility-jamo tables is enough.
    private static let choseong =
        Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ".unicodeScalars)         // U+1100…U+1112
    private static let jungseong =
        Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ".unicodeScalars)       // U+1161…U+1175
    private static let jongseong =
        Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ".unicodeScalars) // U+11A8…U+11C2

    // MARK: - Kana

    /// Maps the combining (semi-)voiced sound marks to their spacing forms, which
    /// render beside the previous kana instead of stacking onto it:
    /// U+3099 → U+309B (`゛`), U+309A → U+309C (`゜`).
    private static func spacingKanaMark(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        switch scalar.value {
        case 0x3099: return Unicode.Scalar(0x309B)!
        case 0x309A: return Unicode.Scalar(0x309C)!
        default: return scalar
        }
    }

    // MARK: - Latin

    /// Prefixed before each combining diacritical mark so it renders as its own
    /// floating glyph (the convention the Unicode charts use) rather than
    /// stacking invisibly onto the previous letter.
    private static let dottedCircle = Unicode.Scalar(0x25CC)!  // ◌
}
