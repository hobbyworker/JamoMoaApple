import Foundation
import Presentation

extension ListLocale {
    /// The user's language for the tests, fixed: Korean, the Gregorian calendar in Seoul's time zone, and Finder's
    /// order spelled out for that locale.
    static let fixed = ListLocale(
        locale: Locale(identifier: "ko_KR"),
        calendar: Calendar(identifier: .gregorian),
        timeZone: TimeZone(identifier: "Asia/Seoul")!,
        collate: { lhs, rhs in
            lhs.compare(rhs, options: [.caseInsensitive, .numeric, .widthInsensitive, .forcedOrdering],
                        range: nil, locale: Locale(identifier: "ko_KR"))
        })
}
