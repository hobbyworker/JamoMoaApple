import Domain
import Foundation

/// ``AppSystem`` that records what it was asked.
@MainActor
public final class FakeAppSystem: AppSystem {
    public var launchesAtLogin = false
    /// The system refuses login-item changes (as when the user must approve).
    public var refusesLoginItems = false
    public private(set) var dockIconCalls: [Bool] = []
    /// What the next launch was told to run in — `.some(nil)` for the system's own order.
    public private(set) var preferredLanguages: [[String]?] = []
    /// Launch Services can't open the new instance.
    public var failsToOpenNewInstance = false
    public private(set) var openAttempts = 0
    public private(set) var quits = 0

    public init() {}

    public func setLaunchesAtLogin(_ on: Bool) throws(FileFailure) {
        guard !refusesLoginItems else { throw .fake(.fileWriteNoPermission) }
        launchesAtLogin = on
    }

    public func showDockIcon(_ shows: Bool) {
        dockIconCalls.append(shows)
    }

    public func setPreferredLanguages(_ codes: [String]?) {
        preferredLanguages.append(codes)
    }

    public func openNewInstance() async throws(FileFailure) {
        openAttempts += 1
        if failsToOpenNewInstance { throw .fake(.fileReadNoSuchFile) }
    }

    public func quit() {
        quits += 1
    }
}

/// ``Clipboard`` that keeps what was copied.
@MainActor
public final class RecordingClipboard: Clipboard {
    public private(set) var copies: [String] = []

    public init() {}

    public func copy(_ text: String) {
        copies.append(text)
    }
}

/// ``FileRevealing`` that keeps what was shown.
@MainActor
public final class RecordingFinder: FileRevealing {
    public private(set) var reveals: [[URL]] = []

    public init() {}

    public func reveal(_ urls: [URL]) {
        reveals.append(urls)
    }
}

/// ``GlobalShortcuts`` in memory; a test presses a shortcut with ``press(_:)``.
@MainActor
public final class FakeGlobalShortcuts: GlobalShortcuts {
    public private(set) var chords: [SummonTarget: KeyChord] = [:]
    private var actions: [SummonTarget: [@MainActor () -> Void]] = [:]

    public init() {}

    public func chord(for target: SummonTarget) -> KeyChord? {
        chords[target]
    }

    public func setChord(_ chord: KeyChord?, for target: SummonTarget) {
        chords[target] = chord
    }

    public func onPress(_ target: SummonTarget, _ action: @escaping @MainActor () -> Void) {
        actions[target, default: []].append(action)
    }

    public func press(_ target: SummonTarget) {
        for action in actions[target] ?? [] { action() }
    }
}

/// ``DeveloperLogStore`` in memory.
public nonisolated final class InMemoryDeveloperLogStore: DeveloperLogStore, @unchecked Sendable {
    // `@unchecked Sendable`: `entries` is only touched under `lock`.
    private let lock = NSLock()
    private var entries: [DeveloperLogEntry]

    public init(_ entries: [DeveloperLogEntry] = []) {
        self.entries = entries
    }

    public var stored: [DeveloperLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    public func load() -> [DeveloperLogEntry] { stored }

    /// The `limit` the last append was given.
    public var lastLimit: Int? {
        lock.lock()
        defer { lock.unlock() }
        return limit
    }

    private var limit: Int?

    public func append(_ newEntries: [DeveloperLogEntry], keepingLast limit: Int) {
        lock.lock()
        defer { lock.unlock() }
        entries = Array((entries + newEntries).suffix(limit))
        self.limit = limit
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
    }

    /// Saved copies' entries, keyed by path.
    public var copies: [String: [DeveloperLogEntry]] {
        lock.lock()
        defer { lock.unlock() }
        return savedCopies
    }

    private var savedCopies: [String: [DeveloperLogEntry]] = [:]

    public var copyFileExtension: String { "log" }

    /// Every copy fails, the way a full disk refuses one. Set before the fake is handed over.
    public var failsSavingCopies = false

    public func saveCopy(_ entries: [DeveloperLogEntry], to url: URL) throws(FileFailure) {
        if failsSavingCopies { throw .fake(.fileWriteOutOfSpace) }
        lock.lock()
        defer { lock.unlock() }
        savedCopies[url.path] = entries
    }
}

/// An id source that counts: `00000000-0000-0000-0000-000000000001`, then …02, and so on — a test's stand-in for the
/// composition root's `{ UUID() }`, so the identity a value gets is known.
public nonisolated final class SequentialIDs: @unchecked Sendable {
    // `@unchecked Sendable`: `issued` is only touched under `lock`.
    private let lock = NSLock()
    private var issued = 0

    public init() {}

    public func next() -> UUID {
        lock.lock()
        defer { lock.unlock() }
        issued += 1
        return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", issued))!
    }

    /// The source as the use cases and view models take it.
    public var source: @Sendable () -> UUID {
        { [self] in next() }
    }
}
