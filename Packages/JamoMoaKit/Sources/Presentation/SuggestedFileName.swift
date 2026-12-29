import Foundation

/// The name a save panel suggests for a file the app writes: `<stem>-<kind>-<yyyyMMdd-HHmmss>.<extension>` — the
/// moment it is written, in the user's time zone, so successive files don't collide and sort by time.
nonisolated enum SuggestedFileName {
    static func make(stem: String, kind: String, at date: Date, in timeZone: TimeZone, fileExtension: String) -> String {
        let stamp = Date.VerbatimFormatStyle(
            format: """
            \(year: .padded(4))\(month: .twoDigits)\(day: .twoDigits)-\
            \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)
            """,
            locale: Locale(identifier: "en_US_POSIX"), timeZone: timeZone, calendar: Calendar(identifier: .gregorian))
        return "\(stem)-\(kind)-\(date.formatted(stamp)).\(fileExtension)"
    }
}
