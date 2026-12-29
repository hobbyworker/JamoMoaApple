import Domain
import Foundation

/// Hand-fired ``FolderEventSource`` — tests are the "filesystem" here.
public nonisolated final class FakeFolderEventSource: FolderEventSource, @unchecked Sendable {
    // `@unchecked Sendable`: `registrations` is only touched under `lock`.
    public final class Observation: FolderObservation, @unchecked Sendable {
        public private(set) var isCancelled = false
        public func cancel() { isCancelled = true }
    }

    private struct Registration {
        let path: String
        let handler: @Sendable (FolderEvent) -> Void
        let observation: Observation
    }

    private let lock = NSLock()
    private var registrations: [Registration] = []
    private var refusesToStart = false

    public init() {}

    /// The system starts no watch — as when it has no stream to give.
    public var failsToStart: Bool {
        get { lock.withLock { refusesToStart } }
        set { lock.withLock { refusesToStart = newValue } }
    }

    public func observe(_ url: URL, onEvent: @escaping @Sendable (FolderEvent) -> Void) -> FolderObservation? {
        guard !failsToStart else { return nil }
        let observation = Observation()
        lock.lock()
        registrations.append(Registration(path: url.path, handler: onEvent, observation: observation))
        lock.unlock()
        return observation
    }

    public var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return registrations.filter { !$0.observation.isCancelled }.count
    }

    /// Delivers `event` to every live watch, like FSEvents would.
    public func fire(_ event: FolderEvent) {
        lock.lock()
        let live = registrations.filter { !$0.observation.isCancelled }
        lock.unlock()
        for registration in live { registration.handler(event) }
    }

    /// Delivers `event` to every watch there was, ended ones too — an event that was on its way when its watch ended.
    public func fireLate(_ event: FolderEvent) {
        lock.lock()
        let all = registrations
        lock.unlock()
        for registration in all { registration.handler(event) }
    }
}

/// Bookmarks without real security-scoped bookmarks: the "bookmark" is just the path's UTF-8 bytes.
public nonisolated final class FakeBookmarks: FolderBookmarking, @unchecked Sendable {
    // `@unchecked Sendable`: tests set the switches before handing the fake over, and `asking` is only touched under
    // `lock`.
    public var failsResolution = false
    /// No bookmark can be made — the system refuses the folder.
    public var failsMaking = false
    /// Resolutions report the bookmark stale, as after a move.
    public var reportsStale = false
    /// Where a resolution says the folder is now — the bookmark's path when `nil`.
    public var movedTo: String?
    public private(set) var madeBookmarks = 0
    /// For each resolution in turn, whether the system might ask the user.
    public var mayAsk: [Bool] { lock.withLock { asking } }
    private var asking: [Bool] = []
    private let lock = NSLock()
    /// Paths whose resolution waits, each for its semaphore.
    private var held: [String: DispatchSemaphore] = [:]

    public init() {}

    /// Resolving the bookmark of `path` waits until the returned semaphore is signalled — a server being connected.
    public func holdResolution(of path: String) -> DispatchSemaphore {
        let semaphore = DispatchSemaphore(value: 0)
        held[path] = semaphore
        return semaphore
    }

    public func makeBookmark(for url: URL) throws(FileFailure) -> Data {
        if failsMaking { throw .fake(.fileReadNoPermission) }
        madeBookmarks += 1
        return Data(url.path.utf8)
    }

    public func resolve(_ data: Data, mayAsk: Bool) throws(FileFailure) -> ResolvedFolder {
        lock.withLock { asking.append(mayAsk) }
        held[String(decoding: data, as: UTF8.self)]?.wait()
        if failsResolution { throw .fake(.fileNoSuchFile) }
        let path = movedTo ?? String(decoding: data, as: UTF8.self)
        return ResolvedFolder(url: URL(fileURLWithPath: path), isStale: reportsStale)
    }
}

/// ``ScopedAccess`` that grants every request and counts what is still held.
public nonisolated final class FakeScopedAccess: ScopedAccess, @unchecked Sendable {
    // `@unchecked Sendable`: `held` is only touched under `lock`.
    private let lock = NSLock()
    private var held: [String] = []

    public init() {}

    /// Paths currently held, in the order they were taken.
    public var heldPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return held
    }

    public func begin(_ url: URL) -> ScopedAccessToken {
        lock.lock()
        held.append(url.path)
        lock.unlock()
        return Token(path: url.path, access: self)
    }

    fileprivate func release(_ path: String) {
        lock.lock()
        defer { lock.unlock() }
        if let index = held.firstIndex(of: path) { held.remove(at: index) }
    }

    private struct Token: ScopedAccessToken {
        let path: String
        let access: FakeScopedAccess
        func end() { access.release(path) }
    }
}

/// ``FileCopying`` onto an ``InMemoryFileSystem``: the copy appears as a new entry.
public nonisolated final class InMemoryCopier: FileCopying, @unchecked Sendable {
    // `@unchecked Sendable`: `failing`, `whileCopying` and `passedOver` are set before a copy is asked for; what changes
    // is under `lock`.
    private let lock = NSLock()
    private let fileSystem: InMemoryFileSystem
    private var isAbandoned = false
    /// Source paths whose copy throws.
    public var failing: Set<String> = []
    /// What happens in the middle of a copy.
    public var whileCopying: @Sendable () -> Void = {}
    /// How many sockets, pipes and devices each copy says it passed over.
    public var passedOver = 0

    public init(fileSystem: InMemoryFileSystem) {
        self.fileSystem = fileSystem
    }

    @discardableResult
    public func copyItem(at source: URL, to destination: URL) throws(FileFailure) -> Int {
        if failing.contains(source.path) { throw .fake(.fileWriteNoPermission) }
        whileCopying()
        let entry = try fileSystem.rawEntry(at: source)
        // A name that is taken is left alone, as the real copier leaves it.
        if (try? fileSystem.rawEntry(at: destination)) != nil { throw .fake(.fileWriteFileExists) }
        fileSystem.add(destination.path, isDirectory: entry.isDirectory)
        return passedOver
    }

    /// Whether ``abandonCopies()`` was called.
    public var hasAbandoned: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isAbandoned
    }

    public func abandonCopies() {
        lock.lock()
        defer { lock.unlock() }
        isAbandoned = true
    }
}

/// ``FileMetadataReading`` from a table.
public nonisolated final class FakeMetadataReader: FileMetadataReading, @unchecked Sendable {
    // `@unchecked Sendable`: state is only touched under `lock`.
    private let lock = NSLock()
    private var table: [String: FileMetadata]
    private var reads = 0

    public init(_ table: [String: FileMetadata] = [:]) {
        self.table = table
    }

    public var readCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }

    public func metadata(of url: URL) -> FileMetadata? {
        lock.lock()
        defer { lock.unlock() }
        reads += 1
        return table[url.path]
    }
}

public extension DispatchSemaphore {
    /// Waits, off the calling task, until the semaphore is signalled — for a while at most, so a test whose other
    /// side never gets there fails instead of hanging. Returns whether it was signalled.
    @discardableResult
    func signalled(within seconds: Int = 10) async -> Bool {
        await withCheckedContinuation { done in
            DispatchQueue.global().async {
                done.resume(returning: self.wait(timeout: .now() + .seconds(seconds)) == .success)
            }
        }
    }
}

public extension FileFailure {
    /// A failure as a fake throws it: the Cocoa error's domain and code, and a stand-in for what the system says.
    static func fake(_ code: CocoaError.Code) -> FileFailure {
        FileFailure(domain: NSCocoaErrorDomain, code: code.rawValue, systemText: "fake failure \(code.rawValue)")
    }
}
