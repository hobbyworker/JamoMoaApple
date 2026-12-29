import Foundation

/// Finder-style abbreviation chain for the date columns, the date-format
/// analog of ``KindAbbreviation``: verbosity steps down before any ellipsis —
///
///     "2026년 5월 16일 오후 8:52" → "2026. 5. 16. 오후 8:52" → "2026. 5. 16."
///
/// Every step is a real `Date.FormatStyle`, so each locale renders its own
/// conventions at each stage (en: "May 16, 2026 at 8:52 PM" → "5/16/2026,
/// 8:52 PM" → "5/16/2026"). Adjacent duplicates are collapsed for locales
/// where two stages coincide. The locale, calendar and time zone are the
/// caller's — the user's, handed over by the composition root.
nonisolated enum DateAbbreviation {
    static func variants(of date: Date, locale: Locale, calendar: Calendar, timeZone: TimeZone) -> [String] {
        let styles: [Date.FormatStyle] = [
            Date.FormatStyle(date: .long, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone),
            Date.FormatStyle(date: .numeric, time: .shortened, locale: locale, calendar: calendar, timeZone: timeZone),
            Date.FormatStyle(date: .numeric, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone),
        ]
        var result: [String] = []
        for style in styles {
            let formatted = style.format(date)
            if formatted != result.last {
                result.append(formatted)
            }
        }
        return result
    }
}

/// Finder-style abbreviation chain for a file-kind string. As the Kind
/// column narrows, Finder doesn't ellipsize the kind right away — it *drops
/// generic words* first and only truncates when no droppable word remains:
///
///     "JPEG 이미지"                              → "JPEG"
///     "Keynote 문서"                             → "Keynote"         → "Ke…ote"
///     "일반 텍스트 문서"                         → "일반 텍스트"     → "텍스트"
///     "Microsoft Excel 97-2004 Workbook (.xls)"  → (no generic word) → "Micro…ls)"
///
/// ``variants(of:)`` reproduces that: longest-first candidates built by
/// stripping *trailing* generic words (`이미지` / `문서` / `image` / `document` …),
/// then *leading* generic modifiers (`일반` / `plain` …). Space-less CJK kinds
/// (ja: `標準テキスト書類`) are handled by literal suffix/prefix stripping.
/// The display layer picks the longest variant that fits the column and
/// falls back to ellipsis inside the last one — and the in-place expansion
/// popup shows the *displayed variant* untruncated, which is also exactly
/// what Finder does ("Ke…ote" expands to "Keynote", not "Keynote 문서").
public nonisolated enum KindAbbreviation {
    /// Generic words droppable from the END of a kind — the category nouns
    /// every kind of that family repeats (ko / en / ja / vi).
    private static let trailingGenerics: [String] = [
        // ko
        "이미지", "문서", "동영상", "오디오", "파일", "아카이브",
        // en (lowercased for comparison)
        "image", "document", "movie", "audio", "file", "archive",
        // ja (also used by the no-space suffix pass)
        "書類", "イメージ", "画像", "ムービー", "オーディオ", "ファイル",
        // vi ("hình ảnh" / "tài liệu" drop token by token)
        "ảnh", "hình", "liệu", "tài", "phim", "tệp",
    ]

    /// Generic modifiers droppable from the FRONT once the tail is gone —
    /// "일반 텍스트" → "텍스트".
    private static let leadingGenerics: [String] = [
        "일반", "plain", "標準", "thuần",
    ]

    /// Longest-first display candidates. The first element is always the
    /// full kind; the last is the most abbreviated form worth showing.
    public static func variants(of kind: String) -> [String] {
        var result = [kind]

        // Pass 1: space-separated word dropping (ko/en/vi kinds).
        var words = kind.split(separator: " ").map(String.init)
        while words.count > 1, trailingGenerics.contains(words[words.count - 1].lowercased()) {
            words.removeLast()
            result.append(words.joined(separator: " "))
        }
        while words.count > 1, leadingGenerics.contains(words[0].lowercased()) {
            words.removeFirst()
            result.append(words.joined(separator: " "))
        }

        // Pass 2: literal suffix/prefix stripping for space-less CJK kinds
        // (ja: 標準テキスト書類 → 標準テキスト → テキスト). Runs on the
        // shortest form so both passes compose, one word at a time like
        // the first pass.
        var current = result[result.count - 1]
        while let suffix = trailingGenerics.first(where: { current.count > $0.count + 1 && current.hasSuffix($0) }) {
            current = String(current.dropLast(suffix.count))
            result.append(current)
        }
        while let prefix = leadingGenerics.first(where: { current.count > $0.count + 1 && current.hasPrefix($0) }) {
            current = String(current.dropFirst(prefix.count))
            result.append(current)
        }

        return result
    }
}
