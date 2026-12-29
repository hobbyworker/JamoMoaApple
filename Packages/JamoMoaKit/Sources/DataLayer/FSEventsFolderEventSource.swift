import CoreServices
import Domain
import Foundation

/// ``FolderEventSource`` backed by FSEvents.
///
/// Why FSEvents (and not `DispatchSource` on an open fd): it watches a whole
/// subtree with one stream — which is exactly the watched-folder semantic —
/// and its `latency` parameter coalesces a burst of file operations (a Finder
/// copy of many files, an unzip) into one callback for free, so no debounce
/// timer is needed on our side.
///
/// The callback's paths are deliberately ignored. FSEvents hands back path
/// strings whose normalization form is not ours to trust; the engine treats
/// every event as "something changed, rescan through the raw-byte gateway".
public nonisolated struct FSEventsFolderEventSource: FolderEventSource {
    /// Seconds FSEvents waits to batch events before calling back. One second
    /// keeps mid-copy churn from triggering a scan per file while still
    /// feeling immediate to the user.
    private let latency: TimeInterval

    public init(latency: TimeInterval = 1.0) {
        self.latency = latency
    }

    public func observe(
        _ url: URL,
        onEvent: @escaping @Sendable (FolderEvent) -> Void
    ) -> FolderObservation? {
        FSEventsObservation(url: url, latency: latency, onEvent: onEvent)
    }
}

/// Holds the Swift-side callback across the C boundary. Passed to the stream
/// as its `info` pointer (manually retained; released on `cancel()`).
private nonisolated final class FSEventsCallbackBox: Sendable {
    let onEvent: @Sendable (FolderEvent) -> Void
    init(onEvent: @escaping @Sendable (FolderEvent) -> Void) {
        self.onEvent = onEvent
    }
}

/// One live FSEvents stream. Thread-safe and idempotent `cancel()`; also
/// cancels on deinit so a dropped token can't leak a running stream.
private nonisolated final class FSEventsObservation: FolderObservation, @unchecked Sendable {
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    private var box: Unmanaged<FSEventsCallbackBox>?
    /// FSEvents needs *some* queue to deliver on; a private serial queue keeps
    /// delivery off the main thread (the engine hops to its actor itself).
    private let queue = DispatchQueue(label: "FSEventsFolderEventSource")

    /// `nil` when the system made no stream, or made one and didn't start it.
    init?(url: URL, latency: TimeInterval, onEvent: @escaping @Sendable (FolderEvent) -> Void) {
        let box = Unmanaged.passRetained(FSEventsCallbackBox(onEvent: onEvent))

        var context = FSEventStreamContext(
            version: 0,
            info: box.toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        // `kFSEventStreamCreateFlagWatchRoot` adds a `RootChanged` event when
        // the watched directory itself is moved/renamed — mapped to
        // `.rootMoved` below so the engine can re-resolve its bookmark.
        let callback: FSEventStreamCallback = { _, info, numEvents, _, eventFlags, _ in
            guard let info else { return }
            let box = Unmanaged<FSEventsCallbackBox>.fromOpaque(info).takeUnretainedValue()
            var sawRootChange = false
            for index in 0..<numEvents
            where eventFlags[index] & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 {
                sawRootChange = true
            }
            // One callback = one batch = one engine-side rescan; per-path
            // detail is discarded on purpose (see the type-level doc).
            box.onEvent(sawRootChange ? .rootMoved : .contentsChanged)
        }

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)
        ) else {
            box.release()
            return nil
        }

        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            box.release()
            return nil
        }
        self.stream = stream
        self.box = box
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        box?.release()
        box = nil
    }

    deinit {
        cancel()
    }
}
