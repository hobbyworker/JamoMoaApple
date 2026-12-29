import Domain
import Foundation
import Observation

/// A line of the developer log, as values. Whoever has something to say hands one over; the app words it.
public nonisolated enum DeveloperLogLine: Sendable, Equatable {
    /// A name copied from a row: before and after the copy options reshaped it, each spelled out.
    case copied(original: String, copied: String)
    /// Full paths, the decomposed side spelled out.
    case composed(from: String, to: String)
    case decomposed(from: String, to: String)
    case composeFailed(path: String, reason: FailureReason)
    case decomposeFailed(path: String, reason: FailureReason)
    case couldNotAddWatchedFolder(path: String, reason: FailureReason)
    case watchedFolderUnavailable(path: String, reason: FailureReason)
    /// A watched folder that is open, and that the system started no watch on.
    case watchedFolderNotFollowed(path: String)
    /// A watched folder's activity line, logged as it reads in the feed.
    case activity(WatchedFolderCoordinator.Activity.Kind)
    /// A Shortcuts file action's run.
    case intentConverted(ConversionDirection, ConversionResult)
    /// An immediate Finder service's run.
    case serviceConverted(ConversionDirection, ConversionResult)
    /// An archive made, by its full path.
    case compressed(path: String)
    case compressFailed(path: String, reason: FailureReason)
    /// A run's banner the system didn't let through — the permission isn't given.
    case notificationWithheld(ConversionDirection, ConversionResult)
}

/// Where a view model writes its developer-log lines. Set by the composition root; nil writes nothing. The lines are
/// made only while developer mode is on — making them can cost more than the work they tell of.
public typealias DeveloperLogWriter = @MainActor (_ lines: () -> [DeveloperLogLine]) -> Void

/// One line the log window shows.
public nonisolated struct DeveloperLogRow: Identifiable, Sendable {
    /// Identifies the row while the app runs — not kept, so every load and every new line gets a fresh one.
    public let id: UUID
    public let timestamp: Date
    public let message: String

    init(_ entry: DeveloperLogEntry, id: UUID) {
        self.id = id
        timestamp = entry.timestamp
        message = entry.message
    }
}

/// The developer log: the lines the app writes while developer mode is on, kept between launches through the Domain's
/// ``DeveloperLogBook`` — the latest ``DeveloperLogBook/capacity`` of them. The log window reads ``rows``; whoever has
/// something to say appends lines.
@MainActor
@Observable
public final class DeveloperLog {
    public private(set) var rows: [DeveloperLogRow]

    /// Developer mode: lines are kept while it is on. Turning it off deletes them.
    public var isRecording: Bool {
        didSet {
            guard isRecording != oldValue else { return }
            book.setRecording(isRecording)
            if !isRecording {
                rows.removeAll()
            }
        }
    }

    /// Whether the log window is offered: it is developer mode's, so with the mode off it isn't opened, and an open one
    /// closes — there would be no way back to it.
    public var offersWindow: Bool {
        isRecording
    }

    /// Why the last saved copy couldn't be written, for the log window to tell — `nil` when there is nothing to tell.
    /// ``dismissCopyFailure()`` clears it once the user has seen it.
    public private(set) var copyFailure: FailureReason?

    @ObservationIgnored private let book: DeveloperLogBook
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let timeZone: TimeZone
    @ObservationIgnored private let newID: @Sendable () -> UUID
    @ObservationIgnored private let locale: Locale
    @ObservationIgnored private let words: @MainActor (DeveloperLogLine) -> String

    /// - Parameters:
    ///   - newID: each row's identity — handed in, like the clock.
    ///   - timeZone: the user's, which a saved copy's suggested name tells the time in.
    ///   - locale: the user's language, which the search matches text by.
    ///   - words: how a line reads — the app's `Developer` table.
    public init(book: DeveloperLogBook, now: @escaping @Sendable () -> Date, timeZone: TimeZone,
                newID: @escaping @Sendable () -> UUID, locale: Locale,
                words: @escaping @MainActor (DeveloperLogLine) -> String) {
        self.book = book
        self.now = now
        self.timeZone = timeZone
        self.newID = newID
        self.locale = locale
        self.words = words
        isRecording = book.isRecording
        rows = book.load().map { DeveloperLogRow($0, id: newID()) }
    }

    public func append(_ message: String) {
        append([message])
    }

    /// Many lines at once — one change and **one** write, not one per line. A whole-list convert can change tens of
    /// thousands of items.
    public func append(_ messages: [String]) {
        guard isRecording, !messages.isEmpty else { return }
        let timestamp = now()
        let entries = messages.map { DeveloperLogEntry(timestamp: timestamp, message: $0) }
        rows.append(contentsOf: entries.map { DeveloperLogRow($0, id: newID()) })
        if rows.count > book.capacity {
            rows.removeFirst(rows.count - book.capacity)
        }
        book.append(entries)
    }

    /// Lines as values, worded the way the app words them.
    public func append(_ lines: [DeveloperLogLine]) {
        guard isRecording else { return }
        append(lines.map(words))
    }

    /// Lines made only while developer mode is on.
    public func append(_ lines: () -> [DeveloperLogLine]) {
        guard isRecording else { return }
        append(lines())
    }

    /// The rows whose message holds `query`, case aside and as the user's language matches text — every row for an
    /// empty query. The log window's search.
    public func rows(matching query: String) -> [DeveloperLogRow] {
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.message.range(of: query, options: .caseInsensitive, locale: locale) != nil }
    }

    /// Empties the log, kept copy included.
    public func clear() {
        rows.removeAll()
        book.clear()
    }

    /// The name the save panel suggests for a copy — `<fileStem>-log-<yyyyMMdd-HHmmss>.<extension>`, the moment it is
    /// saved in the user's time zone.
    public func suggestedCopyName(fileStem: String) -> String {
        SuggestedFileName.make(stem: fileStem, kind: "log", at: now(), in: timeZone, fileExtension: copyFileExtension)
    }

    /// The filename extension a saved copy takes.
    public var copyFileExtension: String {
        book.copyFileExtension
    }

    /// Whether there is a copy to save of `rows` — the ones the window shows: not of none.
    public func canExport(_ rows: [DeveloperLogRow]) -> Bool {
        !rows.isEmpty
    }

    /// Saves `rows` — the ones the window shows — to a file the user chose, in the copy's own form. When that fails, the
    /// user is told why (``copyFailure``). No file is written of no rows.
    public func export(_ rows: [DeveloperLogRow], to url: URL) {
        guard canExport(rows) else { return }
        do {
            try book.saveCopy(rows.map { DeveloperLogEntry(timestamp: $0.timestamp, message: $0.message) }, to: url)
        } catch {
            copyFailure = FailureReason(error)
        }
    }

    /// The user has seen the failure.
    public func dismissCopyFailure() {
        copyFailure = nil
    }
}
