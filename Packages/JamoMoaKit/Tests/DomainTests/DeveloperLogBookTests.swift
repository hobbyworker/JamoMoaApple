import Domain
import Fakes
import Foundation
import Testing

/// The developer log's rules: kept only while developer mode is on, the latest lines only, deleted when it is turned
/// off — and a log left from while it was on goes the next time it is read with the mode off.
struct DeveloperLogBookTests {
    private static func entries(_ messages: String...) -> [DeveloperLogEntry] {
        messages.map { DeveloperLogEntry(timestamp: .distantPast, message: $0) }
    }

    @Test func developerModeIsOffUntilTurnedOn() {
        let book = DeveloperLogBook(store: InMemoryDeveloperLogStore(), preferences: InMemoryPreferenceStore())
        #expect(!book.isRecording)
    }

    @Test func nothingIsKeptWhileOff() {
        let store = InMemoryDeveloperLogStore()
        let book = DeveloperLogBook(store: store, preferences: InMemoryPreferenceStore())

        book.append(Self.entries("dropped"))

        #expect(store.stored.isEmpty)
        #expect(store.lastLimit == nil)
    }

    @Test func linesAreKeptWhileOnUpToTheCapacity() {
        let store = InMemoryDeveloperLogStore()
        let book = DeveloperLogBook(store: store, preferences: InMemoryPreferenceStore([.developerMode: true]),
                                    capacity: 2)

        book.append(Self.entries("1", "2", "3"))

        #expect(store.stored.map(\.message) == ["2", "3"])
        #expect(store.lastLimit == 2)
        #expect(DeveloperLogBook(store: store, preferences: InMemoryPreferenceStore()).capacity == 10_000)
    }

    @Test func turningItOffDeletesWhatWasKept() {
        let store = InMemoryDeveloperLogStore(Self.entries("kept"))
        let preferences = InMemoryPreferenceStore([.developerMode: true])
        let book = DeveloperLogBook(store: store, preferences: preferences)

        book.setRecording(false)

        #expect(preferences.bool(.developerMode) == false)
        #expect(store.stored.isEmpty)

        book.setRecording(true)
        #expect(book.isRecording)
    }

    /// An import or a reset turns developer mode off without going through the switch — the next read deletes the
    /// log it left.
    @Test func aLogLeftWithDeveloperModeOffGoesWhenRead() {
        let store = InMemoryDeveloperLogStore(Self.entries("left"))
        let book = DeveloperLogBook(store: store, preferences: InMemoryPreferenceStore())

        #expect(book.load().isEmpty)
        #expect(store.stored.isEmpty)
    }

    @Test func readingHandsTheLatestLines() {
        let store = InMemoryDeveloperLogStore(Self.entries("1", "2", "3"))
        let book = DeveloperLogBook(store: store, preferences: InMemoryPreferenceStore([.developerMode: true]),
                                    capacity: 2)

        #expect(book.load().map(\.message) == ["2", "3"])
    }
}
