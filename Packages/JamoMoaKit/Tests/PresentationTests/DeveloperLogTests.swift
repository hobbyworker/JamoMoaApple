import Domain
import Fakes
import Foundation
import Presentation
import Testing

/// The developer log: one batch per append, the injected clock's time and ids, lines worded the way the app words
/// them, the search in the user's language, and a clear that empties the kept copy too — and only while developer mode
/// is on, the latest lines only, deleted when it is turned off.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DeveloperLogTests {
    private func makeLog(_ store: InMemoryDeveloperLogStore = InMemoryDeveloperLogStore(),
                         preferences: InMemoryPreferenceStore = InMemoryPreferenceStore([.developerMode: true]),
                         capacity: Int = 10_000,
                         now: Date = .distantPast, timeZone: TimeZone = TimeZone(identifier: "UTC")!,
                         locale: Locale = Locale(identifier: "en_US")) -> DeveloperLog {
        DeveloperLog(book: DeveloperLogBook(store: store, preferences: preferences, capacity: capacity),
                     now: { now }, timeZone: timeZone,
                     newID: SequentialIDs().source, locale: locale, words: { line in "worded \(line)" })
    }

    /// With developer mode off nothing is kept: a log left from while it was on goes at launch, and a line is dropped.
    @Test func nothingIsKeptWithDeveloperModeOff() {
        let store = InMemoryDeveloperLogStore([DeveloperLogEntry(timestamp: .distantPast, message: "left")])
        let log = makeLog(store, preferences: InMemoryPreferenceStore())

        #expect(!log.isRecording)
        #expect(log.rows.isEmpty)
        #expect(store.stored.isEmpty)
        log.append(["dropped"])
        log.append([DeveloperLogLine.composed(from: "a", to: "b")])
        #expect(log.rows.isEmpty)
        #expect(store.stored.isEmpty)
    }

    /// Turning developer mode off keeps the choice and deletes every line, in the window and kept.
    @Test func turningDeveloperModeOffDeletesTheLog() {
        let store = InMemoryDeveloperLogStore()
        let preferences = InMemoryPreferenceStore([.developerMode: true])
        let log = makeLog(store, preferences: preferences)
        log.append(["a"])

        log.isRecording = false

        #expect(preferences.bool(.developerMode) == false)
        #expect(log.rows.isEmpty)
        #expect(store.stored.isEmpty)

        log.isRecording = true
        log.append(["b"])
        #expect(preferences.bool(.developerMode) == true)
        #expect(log.rows.map(\.message) == ["b"])
    }

    /// Only the latest lines stay — in the window and kept alike.
    @Test func onlyTheLatestLinesAreKept() {
        let store = InMemoryDeveloperLogStore()
        let log = makeLog(store, capacity: 3)

        log.append(["1", "2"])
        log.append(["3", "4", "5"])

        #expect(log.rows.map(\.message) == ["3", "4", "5"])
        #expect(store.stored.map(\.message) == ["3", "4", "5"])
        #expect(store.lastLimit == 3)
    }

    /// Lines a writer hands over are made only while developer mode is on — making them can cost more than the work.
    @Test func linesAreMadeOnlyWhileDeveloperModeIsOn() {
        let log = makeLog(preferences: InMemoryPreferenceStore())
        var made = 0
        log.append { made += 1; return [DeveloperLogLine.composed(from: "a", to: "b")] }
        #expect(made == 0)

        log.isRecording = true
        log.append { made += 1; return [DeveloperLogLine.composed(from: "a", to: "b")] }
        #expect(made == 1)
        #expect(log.rows.count == 1)
    }

    @Test func appendsInBatchesAndClears() {
        let store = InMemoryDeveloperLogStore([DeveloperLogEntry(timestamp: .distantPast, message: "old")])
        let time = Date(timeIntervalSince1970: 42)
        let log = makeLog(store, now: time)
        #expect(log.rows.map(\.message) == ["old"])

        log.append(["a", "b"])
        #expect(log.rows.map(\.message) == ["old", "a", "b"])
        #expect(store.stored.map(\.timestamp) == [.distantPast, time, time])

        log.clear()
        #expect(log.rows.isEmpty)
        #expect(store.stored.isEmpty)
    }

    @Test func eachRowTakesTheNextIdentity() {
        let log = makeLog(InMemoryDeveloperLogStore([DeveloperLogEntry(timestamp: .distantPast, message: "old")]))
        log.append(["new"])
        #expect(log.rows.map(\.id.uuidString) == ["00000000-0000-0000-0000-000000000001",
                                                  "00000000-0000-0000-0000-000000000002"])
    }

    @Test func linesAreWordedByTheAppsWords() {
        let log = makeLog()
        log.append([DeveloperLogLine.composed(from: "a", to: "b")])
        #expect(log.rows.map(\.message) == ["worded composed(from: \"a\", to: \"b\")"])
    }

    @Test func theSearchMatchesCaseAsideInTheUsersLanguage() {
        let log = makeLog()
        log.append(["Composed: Ä", "Decomposed: b", "other"])
        #expect(log.rows(matching: "").map(\.message) == ["Composed: Ä", "Decomposed: b", "other"])
        #expect(log.rows(matching: "COMPOSED").map(\.message) == ["Composed: Ä", "Decomposed: b"])
        #expect(log.rows(matching: "ä").map(\.message) == ["Composed: Ä"])
        #expect(log.rows(matching: "nothing").isEmpty)

    }

    /// The search the log window ran itself before (`localizedCaseInsensitiveContains`, the current locale) — given the
    /// current locale, the same rows for every query.
    @Test func theSearchIsTheOneTheWindowRan() {
        let messages = ["Composed: 한글 → 한글", "Decomposed: ÄÖÜ", "ISTANBUL ıi", "Straße", "ﬁle", "", "  "]
        let log = makeLog(locale: .current)
        log.append(messages)
        for query in ["한", "äöü", "ÄÖÜ", "istanbul", "ı", "STRASSE", "straße", "fi", " ", "x", "Composed"] {
            #expect(log.rows(matching: query).map(\.message)
                    == messages.filter { $0.localizedCaseInsensitiveContains(query) }, "query \(query)")
        }
    }

    /// A saved copy is the rows the window shows, handed to the store whole — the copy's form is the store's.
    @Test func aSavedCopyIsTheRowsShown() {
        let store = InMemoryDeveloperLogStore()
        let log = makeLog(store, now: Date(timeIntervalSince1970: 42))
        log.append(["한글 line", "other"])
        let file = URL(fileURLWithPath: "/exports/log.log")

        log.export(log.rows(matching: "한글"), to: file)

        #expect(store.copies == [file.path: [DeveloperLogEntry(timestamp: Date(timeIntervalSince1970: 42),
                                                               message: "한글 line")]])
        #expect(log.copyFileExtension == "log")
    }

    /// The suggested name tells the moment of the save in the user's time zone, the way the window named it before —
    /// whatever the time zone the system has.
    /// A copy that can't be written is told, with the system's words, until the user has seen it.
    @Test func aCopyThatCantBeSavedIsTold() {
        let store = InMemoryDeveloperLogStore()
        let log = makeLog(store)
        log.append(["line"])
        log.export(log.rows, to: URL(fileURLWithPath: "/copies/log.txt"))
        #expect(log.copyFailure == nil)

        store.failsSavingCopies = true
        log.export(log.rows, to: URL(fileURLWithPath: "/copies/log.txt"))
        #expect(log.copyFailure?.systemText == FileFailure.fake(.fileWriteOutOfSpace).systemText)

        log.dismissCopyFailure()
        #expect(log.copyFailure == nil)
    }

    /// No rows, no copy: nothing is written, and nothing is told.
    @Test func noCopyIsSavedOfNoRows() {
        let store = InMemoryDeveloperLogStore()
        store.failsSavingCopies = true
        let log = makeLog(store)
        log.append(["line"])
        let none = log.rows(matching: "nothing like it")
        #expect(log.canExport(log.rows))
        #expect(!log.canExport(none))

        log.export(none, to: URL(fileURLWithPath: "/copies/log.txt"))

        #expect(store.copies.isEmpty)
        #expect(log.copyFailure == nil)
    }

    /// The log window is developer mode's: offered while the mode is on, and not once it goes off.
    @Test func theLogWindowIsOfferedOnlyWhileDeveloperModeIsOn() {
        let log = makeLog()
        #expect(log.offersWindow)

        log.isRecording = false
        #expect(!log.offersWindow)
    }

    @Test func aCopyIsNamedForTheMomentInTheUsersTimeZone() {
        let moment = Date(timeIntervalSince1970: 1_764_000_000)              // 16:00:00 UTC
        #expect(makeLog(now: moment, timeZone: TimeZone(identifier: "Asia/Seoul")!)
                    .suggestedCopyName(fileStem: "JamoMoa") == "JamoMoa-log-20251125-010000.log")
        #expect(makeLog(now: moment, timeZone: TimeZone(identifier: "America/Los_Angeles")!)
                    .suggestedCopyName(fileStem: "JamoMoa") == "JamoMoa-log-20251124-080000.log")
    }
}
