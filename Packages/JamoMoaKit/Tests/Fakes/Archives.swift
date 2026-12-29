import Domain
import Foundation

/// ``ArchiveWriting`` that keeps what it was given instead of writing it.
public nonisolated final class RecordingArchive: ArchiveWriting, @unchecked Sendable {
    // `@unchecked Sendable`: the rest is set before the fake is handed over; what changes is under `lock`.
    private let lock = NSLock()
    private var written: [(entries: [ArchiveEntry], url: URL)] = []
    private var isAbandoned = false

    /// Every archive fails with this.
    public var failure: ArchiveFailure?
    /// The shares it tells before it is done.
    public var shares: [Double] = []
    /// It goes on until its task is cancelled.
    public var runsUntilCancelled = false

    public init() {}

    public var fileExtension: String { "zip" }

    /// The archives made, oldest first.
    public var archives: [(entries: [ArchiveEntry], url: URL)] {
        lock.lock()
        defer { lock.unlock() }
        return written
    }

    /// Whether ``abandonArchives()`` was called.
    public var hasAbandoned: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isAbandoned
    }

    public func abandonArchives() {
        lock.lock()
        defer { lock.unlock() }
        isAbandoned = true
    }

    /// The last archive's paths, in order.
    public var paths: [String] { archives.last?.entries.map(\.path) ?? [] }

    public func write(_ entries: [ArchiveEntry], to url: URL,
                      onProgress: @escaping (Double) -> Void) throws(ArchiveFailure) {
        shares.forEach(onProgress)
        while runsUntilCancelled {
            if Task.isCancelled { throw .cancelled }
            Thread.sleep(forTimeInterval: 0.001)
        }
        if let failure { throw failure }
        lock.lock()
        defer { lock.unlock() }
        written.append((entries, url))
    }
}
