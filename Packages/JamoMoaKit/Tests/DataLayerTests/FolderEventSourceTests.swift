@testable import DataLayer
import Domain
import Foundation
import os
import Testing

/// The real event source, on real folders — what the system tells of a folder, and of the volume under it.
@Suite(.timeLimit(.minutes(1)))
struct FolderEventSourceTests {
    @discardableResult
    private func run(_ tool: String, _ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Waits until `events` holds `event`, for at most `seconds`.
    private func waits(for event: FolderEvent, in events: OSAllocatedUnfairLock<[FolderEvent]>,
                       seconds: Double) async -> Bool {
        for _ in 0..<Int(seconds * 20) {
            if events.withLock({ $0.contains(event) }) { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return events.withLock { $0.contains(event) }
    }

    @Test func aChangeInTheFolderIsTold() async throws {
        let folder = try TemporaryFolder()
        let events = OSAllocatedUnfairLock(initialState: [FolderEvent]())
        let observation = FSEventsFolderEventSource(latency: 0.1).observe(folder.url) { event in
            events.withLock { $0.append(event) }
        }
        defer { observation?.cancel() }
        #expect(observation != nil)

        _ = folder.file("a.txt")

        #expect(await waits(for: .contentsChanged, in: events, seconds: 10))
        #expect(!events.withLock { $0.contains(.rootGone) })
    }

    /// A stream says nothing when the volume under the folder is disconnected; the event-only descriptor does, once —
    /// and doesn't keep the volume from being disconnected. Connected again in the same place, the folder is told
    /// to be back, and a second time round goes the same. A disk image, attached where the Finder doesn't show it.
    @Test func aDisconnectedVolumeIsToldAndSoIsItsReturn() async throws {
        let scratch = try TemporaryFolder()
        let image = scratch.url.appendingPathComponent("volume.dmg")
        let mount = scratch.url.appendingPathComponent("mount", isDirectory: true)
        try #require(try run("/usr/bin/hdiutil", "create", "-size", "2m", "-fs", "HFS+", "-volname", "JamoMoaKitTests",
                             image.path) == 0)
        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        var isAttached = true
        defer { if isAttached { _ = try? run("/usr/bin/hdiutil", "detach", "-force", mount.path) } }
        let folder = mount.appendingPathComponent("box", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)

        let events = OSAllocatedUnfairLock(initialState: [FolderEvent]())
        let observation = FSEventsFolderEventSource(latency: 0.1).observe(folder) { event in
            events.withLock { $0.append(event) }
        }
        defer { observation?.cancel() }
        #expect(observation != nil)

        // Not `-force`: the watch must not be what keeps the volume.
        #expect(try run("/usr/bin/hdiutil", "detach", mount.path) == 0)
        isAttached = false

        #expect(await waits(for: .rootGone, in: events, seconds: 10))
        try? await Task.sleep(nanoseconds: 300_000_000)
        #expect(events.withLock { $0.filter { $0 == .rootGone }.count } == 1)
        #expect(!events.withLock { $0.contains(.rootMoved) || $0.contains(.rootBack) })

        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        isAttached = true
        #expect(await waits(for: .rootBack, in: events, seconds: 10))

        events.withLock { $0.removeAll() }
        #expect(try run("/usr/bin/hdiutil", "detach", mount.path) == 0)
        isAttached = false
        #expect(await waits(for: .rootGone, in: events, seconds: 10))
    }

    /// The folder is the volume itself, and an empty directory stays where it was mounted: it isn't back when some
    /// volume is mounted, but when one is mounted there.
    @Test func anEmptyDirectoryWhereTheVolumeWasIsNotItsReturn() async throws {
        let scratch = try TemporaryFolder()
        let image = scratch.url.appendingPathComponent("volume.dmg")
        let mount = scratch.url.appendingPathComponent("mount", isDirectory: true)
        let elsewhere = scratch.url.appendingPathComponent("elsewhere", isDirectory: true)
        for directory in [mount, elsewhere] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        }
        try #require(try run("/usr/bin/hdiutil", "create", "-size", "2m", "-fs", "HFS+", "-volname", "JamoMoaKitTests",
                             image.path) == 0)
        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        var attached: URL? = mount
        defer { if let attached { _ = try? run("/usr/bin/hdiutil", "detach", "-force", attached.path) } }

        let events = OSAllocatedUnfairLock(initialState: [FolderEvent]())
        let observation = FSEventsFolderEventSource(latency: 0.1).observe(mount) { event in
            events.withLock { $0.append(event) }
        }
        defer { observation?.cancel() }

        #expect(try run("/usr/bin/hdiutil", "detach", mount.path) == 0)
        attached = nil
        #expect(await waits(for: .rootGone, in: events, seconds: 10))
        if !FileManager.default.fileExists(atPath: mount.path) {
            try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: false)
        }

        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", elsewhere.path,
                             image.path) == 0)
        attached = elsewhere
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        #expect(!events.withLock { $0.contains(.rootBack) })

        #expect(try run("/usr/bin/hdiutil", "detach", elsewhere.path) == 0)
        attached = nil
        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        attached = mount
        #expect(await waits(for: .rootBack, in: events, seconds: 10))
    }

    /// A watch that was ended tells nothing more — neither that the volume went, nor that it is back.
    @Test func anEndedWatchSaysNothingOfItsVolume() async throws {
        let scratch = try TemporaryFolder()
        let image = scratch.url.appendingPathComponent("volume.dmg")
        let mount = scratch.url.appendingPathComponent("mount", isDirectory: true)
        try #require(try run("/usr/bin/hdiutil", "create", "-size", "2m", "-fs", "HFS+", "-volname", "JamoMoaKitTests",
                             image.path) == 0)
        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        defer { _ = try? run("/usr/bin/hdiutil", "detach", "-force", mount.path) }
        let folder = mount.appendingPathComponent("box", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)

        let events = OSAllocatedUnfairLock(initialState: [FolderEvent]())
        let observation = FSEventsFolderEventSource(latency: 0.1).observe(folder) { event in
            events.withLock { $0.append(event) }
        }
        observation?.cancel()

        #expect(try run("/usr/bin/hdiutil", "detach", mount.path) == 0)
        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        try? await Task.sleep(nanoseconds: 1_000_000_000)

        #expect(events.withLock { $0.isEmpty })
    }
}
