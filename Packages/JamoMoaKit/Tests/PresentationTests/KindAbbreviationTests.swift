import Foundation
@testable import Presentation
import Testing

/// The four canonical Finder behaviors, taken from how Finder itself
/// abbreviates these kinds, plus the space-less CJK pass.
struct KindAbbreviationTests {
    @Test func dropsTrailingGenericWord() {
        #expect(KindAbbreviation.variants(of: "JPEG 이미지") == ["JPEG 이미지", "JPEG"])
        #expect(KindAbbreviation.variants(of: "Keynote 문서") == ["Keynote 문서", "Keynote"])
    }

    @Test func dropsLeadingGenericAfterTrailing() {
        #expect(KindAbbreviation.variants(of: "일반 텍스트 문서")
                == ["일반 텍스트 문서", "일반 텍스트", "텍스트"])
    }

    @Test func kindsWithoutGenericWordsKeepOnlyTheFullForm() {
        // Ellipsis inside the full string is the display layer's job.
        #expect(KindAbbreviation.variants(of: "Microsoft Excel 97-2004 Workbook (.xls)")
                == ["Microsoft Excel 97-2004 Workbook (.xls)"])
    }

    @Test func stripsSpacelessCJKSuffixAndPrefix() {
        #expect(KindAbbreviation.variants(of: "標準テキスト書類")
                == ["標準テキスト書類", "標準テキスト", "テキスト"])
    }

    /// More than one generic word at the end goes one at a time, whichever it is — the same steps on every run.
    @Test func stripsSpacelessGenericsOneAtATime() {
        #expect(KindAbbreviation.variants(of: "JPEG画像ファイル")
                == ["JPEG画像ファイル", "JPEG画像", "JPEG"])
        #expect(KindAbbreviation.variants(of: "JPEGファイル画像")
                == ["JPEGファイル画像", "JPEGファイル", "JPEG"])
    }

    @Test func englishGenericsCompareCaseInsensitively() {
        #expect(KindAbbreviation.variants(of: "Plain Text Document")
                == ["Plain Text Document", "Plain Text", "Text"])
    }

    @Test func singleWordKindStaysPut() {
        #expect(KindAbbreviation.variants(of: "폴더") == ["폴더"])
        #expect(KindAbbreviation.variants(of: "--") == ["--"])
    }
}

/// Structural checks (not exact strings — those follow the locale data of
/// the running OS): three distinct verbosity stages, monotonically shorter,
/// time dropped only in the last.
struct DateAbbreviationTests {
    private let date = Date(timeIntervalSince1970: 1_778_000_000) // May 2026
    private static let calendar = Calendar(identifier: .gregorian)
    private static let seoul = TimeZone(identifier: "Asia/Seoul")!

    @Test func koreanChainHasThreeStagesEndingWithoutTime() {
        let v = DateAbbreviation.variants(of: date, locale: Locale(identifier: "ko_KR"), calendar: Self.calendar,
                                          timeZone: Self.seoul)
        #expect(v.count == 3)
        #expect(v[0].contains("년"))          // long form
        #expect(v[1].contains(":"))           // numeric + time
        #expect(!v[1].contains("년"))
        #expect(!v[2].contains(":"))          // date only
        // No character-count monotonicity check: for single-digit months
        // "2026년 5월 6일…" and "2026. 5. 6.…" have the *same* count
        // (`년`/`월`/`일` swap 1:1 for dots) — the display layer picks by
        // rendered pixel width, where the numeric form genuinely is narrower.
        #expect(v[1].count > v[2].count)
    }

    @Test func englishChainAlsoStepsDown() {
        let v = DateAbbreviation.variants(of: date, locale: Locale(identifier: "en_US"), calendar: Self.calendar,
                                          timeZone: Self.seoul)
        #expect(v.count == 3)
        #expect(v[1].contains(":"))
        #expect(!v[2].contains(":"))
        #expect(v[0].count > v[2].count)
    }

    @Test func adjacentDuplicatesCollapse() {
        // Whatever the locale, the chain must never contain equal neighbors.
        for id in ["ko_KR", "en_US", "ja_JP", "vi_VN"] {
            let v = DateAbbreviation.variants(of: date, locale: Locale(identifier: id), calendar: Self.calendar,
                                              timeZone: Self.seoul)
            for (a, b) in zip(v, v.dropFirst()) {
                #expect(a != b)
            }
        }
    }
}
