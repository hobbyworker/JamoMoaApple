import CoreServices
import Domain
import Foundation
import notify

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
///
/// A stream tells nothing when the directory's volume is disconnected — no
/// `RootChanged`, no unmount event: those are for volumes *under* the watched
/// path. ``VolumeWatch`` tells it, and tells when the directory is back.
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
    private var volumeWatch: VolumeWatch?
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
        volumeWatch = VolumeWatch(url: url, queue: queue, onEvent: onEvent)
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
        volumeWatch?.cancel()
        volumeWatch = nil
    }

    deinit {
        cancel()
    }
}

/// Tells when a directory's volume is disconnected (`.rootGone`), and when a volume is connected in its place again
/// (`.rootBack`).
///
/// An event-only descriptor on the directory doesn't keep the volume from being disconnected, and is revoked when it
/// is. From then on every mount the kernel announces is a reason to look for the volume in the list of what is
/// mounted, where it was. The directory itself isn't asked for: the access to it was given back when it went, and an
/// empty directory may be standing where the volume was. A directory that can't be opened to begin with has no such
/// watch: the stream still tells what changes.
private nonisolated final class VolumeWatch: @unchecked Sendable {
    // `@unchecked Sendable`: every `var` is only touched under `lock`.
    private let lock = NSLock()
    private let url: URL
    private let queue: DispatchQueue
    private let onEvent: @Sendable (FolderEvent) -> Void
    private var descriptorWatch: DispatchSourceFileSystemObject?
    /// Where the directory's volume is mounted, or was.
    private var mountPoint: String?
    private var mountToken: Int32?
    private var isOver = false

    init(url: URL, queue: DispatchQueue, onEvent: @escaping @Sendable (FolderEvent) -> Void) {
        self.url = url
        self.queue = queue
        self.onEvent = onEvent
        lock.withLock { holdDirectory() }
    }

    /// Opens the directory for events only and waits for the descriptor's revocation. Called with the lock held.
    private func holdDirectory() {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_EVTONLY | O_CLOEXEC) } ?? -1
        }
        guard descriptor >= 0 else { return }
        var volume = statfs()
        guard fstatfs(descriptor, &volume) == 0 else {
            close(descriptor)
            return
        }
        mountPoint = Self.mountPoint(of: volume)
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .revoke,
                                                               queue: queue)
        source.setEventHandler { [weak self] in self?.volumeWentAway() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        descriptorWatch = source
    }

    private func volumeWentAway() {
        let tells = lock.withLock { () -> Bool in
            guard !isOver, let descriptorWatch else { return false }
            descriptorWatch.cancel()
            self.descriptorWatch = nil
            var token: Int32 = 0
            let status = notify_register_dispatch(kNotifyVFSMount, &token, queue) { [weak self] _ in
                self?.somethingWasMounted()
            }
            if status == NOTIFY_STATUS_OK { mountToken = token }
            return true
        }
        if tells { onEvent(.rootGone) }
    }

    /// Some volume was mounted: the directory's, if one is where that was.
    private func somethingWasMounted() {
        let tells = lock.withLock { () -> Bool in
            guard !isOver, let mountToken, let mountPoint, Self.isMounted(at: mountPoint) else { return false }
            notify_cancel(mountToken)
            self.mountToken = nil
            holdDirectory()
            return true
        }
        if tells { onEvent(.rootBack) }
    }

    func cancel() {
        lock.withLock {
            isOver = true
            descriptorWatch?.cancel()
            descriptorWatch = nil
            if let mountToken { notify_cancel(mountToken) }
            mountToken = nil
        }
    }

    deinit {
        cancel()
    }

    /// Whether a volume is mounted at `mountPoint` — from the system's list, without asking any volume.
    private static func isMounted(at mountPoint: String) -> Bool {
        // A few more than there are now: one may be mounted between the two calls.
        let room = Int(max(getfsstat(nil, 0, MNT_NOWAIT), 0)) + 8
        var volumes = Array(repeating: statfs(), count: room)
        let count = getfsstat(&volumes, Int32(room * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        return volumes.prefix(Int(max(count, 0))).contains {
            Self.mountPoint(of: $0).utf8.elementsEqual(mountPoint.utf8)
        }
    }

    private static func mountPoint(of volume: statfs) -> String {
        withUnsafeBytes(of: volume.f_mntonname) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
