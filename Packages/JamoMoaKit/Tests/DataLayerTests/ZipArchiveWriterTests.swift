@testable import DataLayer
import Darwin
import Domain
import Foundation
import Testing

/// Real zips, read back by the system's own tools — `unzip` checks every checksum, `ditto` is what Finder unpacks with.
@Suite(.timeLimit(.minutes(1)))
struct ZipArchiveWriterTests {
    private let writer = ZipArchiveWriter(timeZone: TimeZone(identifier: "Asia/Seoul")!)

    private func nfd(_ text: String) -> String { text.decomposedStringWithCanonicalMapping }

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

    /// Unpacks `zip` beside it and returns the folder.
    private func unpack(_ zip: URL, in folder: TemporaryFolder) throws -> URL {
        #expect(try run("/usr/bin/unzip", "-tqq", zip.path) == 0)
        let out = folder.url.appendingPathComponent("out", isDirectory: true)
        #expect(try run("/usr/bin/ditto", "-x", "-k", zip.path, out.path) == 0)
        return out
    }

    /// Each central header's name bytes, flags, method and time fields, as they are in the file.
    private func directory(of zip: URL) throws -> [(name: [UInt8], flags: Int, method: Int, time: Int, date: Int)] {
        let bytes = [UInt8](try Data(contentsOf: zip))
        func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
        let end = bytes.count - 22
        try #require(u32(end) == 0x0605_4B50)
        var at = u32(end + 16)
        return (0..<u16(end + 10)).map { _ in
            let length = u16(at + 28)
            defer { at += 46 + length + u16(at + 30) + u16(at + 32) }
            return (Array(bytes[(at + 46)..<(at + 46 + length)]), u16(at + 8), u16(at + 10), u16(at + 12), u16(at + 14))
        }
    }

    @Test func namesAreWrittenAsGivenAndMarkedAsUnicode() throws {
        let folder = try TemporaryFolder()
        let source = folder.file(nfd("보고서.txt"), contents: Data("내용".utf8))
        let zip = folder.url.appendingPathComponent("a.zip")

        try writer.write([ArchiveEntry(path: "회의", source: folder.url, isDirectory: true),
                          ArchiveEntry(path: "회의/보고서.txt", source: source, isDirectory: false)],
                         to: zip) { _ in }

        let entries = try directory(of: zip)
        #expect(entries.map(\.name) == [Array("회의/".utf8), Array("회의/보고서.txt".utf8)])
        #expect(entries.allSatisfy { $0.flags == 1 << 11 })
        let out = try unpack(zip, in: folder)
        #expect(try Data(contentsOf: out.appendingPathComponent("회의/보고서.txt")) == Data("내용".utf8))
    }

    @Test func dataComesBackTheSameCompressedOnlyWhenThatHelps() throws {
        let folder = try TemporaryFolder()
        // Larger than a piece, so the data goes through in several.
        let text = Data(String(repeating: "자모모아 ", count: 60_000).utf8)
        var generator = SystemRandomNumberGenerator()
        let noise = Data((0..<700_000).map { _ in UInt8.random(in: 0...255, using: &generator) })
        let contents = ["글": text, "잡음": noise, "빈 것": Data()]
        let names = contents.keys.sorted()
        let zip = folder.url.appendingPathComponent("a.zip")

        try writer.write(names.map { ArchiveEntry(path: $0, source: folder.file($0, contents: contents[$0]!),
                                                  isDirectory: false) }, to: zip) { _ in }

        let methods = Dictionary(uniqueKeysWithValues: zip_(names, try directory(of: zip).map(\.method)))
        #expect(methods == ["글": 8, "잡음": 0, "빈 것": 0])
        let size = try #require(try FileManager.default.attributesOfItem(atPath: zip.path)[.size] as? Int)
        #expect(size < noise.count + text.count / 50)
        let out = try unpack(zip, in: folder)
        for name in names {
            #expect(try Data(contentsOf: out.appendingPathComponent(name)) == contents[name])
        }
    }

    private func zip_<A, B>(_ a: [A], _ b: [B]) -> [(A, B)] { Array(zip(a, b)) }

    @Test func permissionsTimesAndLinksAreKept() throws {
        let folder = try TemporaryFolder()
        let script = folder.file("run.sh", contents: Data("#!/bin/sh\n".utf8))
        chmod(script.path, 0o755)
        let modified = Date(timeIntervalSince1970: 1_766_400_000)   // An evening in Seoul, nine hours ahead of UTC
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: script.path)
        let link = folder.url.appendingPathComponent("link")
        symlink("run.sh", link.path)
        let zip = folder.url.appendingPathComponent("a.zip")

        try writer.write([ArchiveEntry(path: "run.sh", source: script, isDirectory: false),
                          ArchiveEntry(path: "link", source: link, isDirectory: false)], to: zip) { _ in }

        let first = try directory(of: zip)[0]
        #expect(first.date == (2025 - 1980) << 9 | 12 << 5 | 22)
        #expect(first.time == 19 << 11 | 40 << 5)
        let out = try unpack(zip, in: folder)
        var info = stat()
        #expect(lstat(out.appendingPathComponent("run.sh").path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o755)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: out.appendingPathComponent("link").path)
                == "run.sh")
    }

    @Test func theArchivesOwnNameIsComposedAndItReplacesWhatWasThere() throws {
        let folder = try TemporaryFolder()
        let place = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("새것".utf8))
        _ = place.file(nfd("회의.zip"), contents: Data("옛것".utf8))

        try writer.write([ArchiveEntry(path: "a.txt", source: source, isDirectory: false)],
                         to: place.url.appendingPathComponent(nfd("회의.zip"))) { _ in }

        let names = try FileSystemRepository().rawEntries(inDirectory: place.url).map(\.rawName)
        #expect(names.map { Array($0.utf8) } == [Array("회의.zip".utf8)])
        #expect(try run("/usr/bin/unzip", "-tqq", place.url.appendingPathComponent("회의.zip").path) == 0)
    }

    @Test func onAFailureWhatWasThereStays() throws {
        let folder = try TemporaryFolder()
        let old = folder.file("a.zip", contents: Data("옛것".utf8))
        let missing = folder.url.appendingPathComponent("gone.txt")

        #expect {
            try writer.write([ArchiveEntry(path: "gone.txt", source: missing, isDirectory: false)], to: old) { _ in }
        } throws: { error in
            guard case .unreadable(let path, let failure) = error as? ArchiveFailure else { return false }
            return path == missing.path && failure.code == Int(ENOENT)
        }
        #expect(try Data(contentsOf: old) == Data("옛것".utf8))

        let nowhere = folder.url.appendingPathComponent("no folder/a.zip")
        #expect {
            try writer.write([ArchiveEntry(path: "a", source: old, isDirectory: false)], to: nowhere) { _ in }
        } throws: { error in
            guard case .unwritable = error as? ArchiveFailure else { return false }
            return true
        }
    }

    /// A pipe has no contents to send. Handed one, the writer makes no archive rather than one that lacks it.
    @Test func whatHasNoContentsIsNotWrittenAround() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("a.txt", contents: Data("a".utf8))
        let pipe = folder.url.appendingPathComponent("pipe")
        #expect(mkfifo(pipe.path, 0o644) == 0)
        let zip = folder.url.appendingPathComponent("a.zip")

        #expect {
            try writer.write([ArchiveEntry(path: "a.txt", source: file, isDirectory: false),
                              ArchiveEntry(path: "pipe", source: pipe, isDirectory: false)], to: zip) { _ in }
        } throws: { error in
            guard case .unreadable(let path, let failure) = error as? ArchiveFailure else { return false }
            return path == pipe.path && failure.code == Int(ENOTSUP)
        }
        #expect(!FileManager.default.fileExists(atPath: zip.path))
    }

    /// The list may compose names on disk while an archive is being made of them.
    @Test func aFileComposedOnDiskMeanwhileIsStillFound() throws {
        let folder = try TemporaryFolder()
        let source = folder.file(nfd("보고서.txt"), contents: Data("내용".utf8))
        try FileSystemRepository().rename(nfd("보고서.txt"), in: folder.url, to: "보고서.txt")
        let zip = folder.url.appendingPathComponent("a.zip")

        try writer.write([ArchiveEntry(path: "보고서.txt", source: source, isDirectory: false)], to: zip) { _ in }
        #expect(try run("/usr/bin/unzip", "-tqq", zip.path) == 0)
    }

    @Test func progressReachesTheEndAndACancelledTaskLeavesNothing() async throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data(repeating: 65, count: 3_000_000))
        let entries = [ArchiveEntry(path: "a.txt", source: source, isDirectory: false)]
        let zip = folder.url.appendingPathComponent("a.zip")

        var shares: [Double] = []
        try writer.write(entries, to: zip) { shares.append($0) }
        #expect(shares.last == 1)
        #expect(shares == shares.sorted())
        try FileManager.default.removeItem(at: zip)

        let writer = self.writer
        let failure = await Task { () -> ArchiveFailure? in
            withUnsafeCurrentTask { $0?.cancel() }
            do throws(ArchiveFailure) {
                try writer.write(entries, to: zip) { _ in }
                return nil
            } catch {
                return error
            }
        }.value
        #expect(failure == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: zip.path))
    }

    /// More entries than the classic end record can count.
    @Test func moreEntriesThanTheClassicFormatCounts() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a")
        let zip = folder.url.appendingPathComponent("a.zip")

        try writer.write((0..<70_000).map { ArchiveEntry(path: "\($0)", source: source, isDirectory: false) },
                         to: zip) { _ in }
        #expect(try run("/usr/bin/unzip", "-tqq", zip.path) == 0)
    }

    /// What is in the folders on the way to an archive's place.
    private func contents(of folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    /// A cancelled one stops at the next entry, however small they all are, and what it would have replaced stays.
    @Test func aCancelledArchiveOfSmallFilesStops() async throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("x".utf8))
        let old = folder.file("a.zip", contents: Data("old".utf8))
        let entries = (0..<200).map { ArchiveEntry(path: "\($0)", source: source, isDirectory: false) }
        let writer = self.writer

        // The shares are told once a percent: the second file's is the first after the cancel.
        let failure = await Task { () -> ArchiveFailure? in
            do throws(ArchiveFailure) {
                try writer.write(entries, to: old) { share in
                    if share >= 0.5 { withUnsafeCurrentTask { $0?.cancel() } }
                    #expect(share < 0.52)
                }
                return nil
            } catch {
                return error
            }
        }.value

        #expect(failure == .cancelled)
        #expect(try Data(contentsOf: old) == Data("old".utf8))
        #expect(try contents(of: folder.url) == ["a.txt", "a.zip"])
    }

    /// Once the archives are to end none begins, and what was there stays.
    @Test func archivesThatAreAbandonedLeaveWhatWasThere() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("x".utf8))
        let old = folder.file("a.zip", contents: Data("old".utf8))
        let writer = ZipArchiveWriter(timeZone: .gmt)

        writer.abandonArchives()

        #expect(throws: ArchiveFailure.cancelled) {
            try writer.write([ArchiveEntry(path: "a.txt", source: source, isDirectory: false)], to: old) { _ in }
        }
        #expect(try Data(contentsOf: old) == Data("old".utf8))
        #expect(try contents(of: folder.url) == ["a.txt", "a.zip"])
    }

    /// One that is abandoned while it is written never takes the place it was meant for.
    @Test func anArchiveAbandonedHalfwayIsNeverPutInItsPlace() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data(repeating: 65, count: 3_000_000))
        let old = folder.file("a.zip", contents: Data("old".utf8))
        let writer = ZipArchiveWriter(timeZone: .gmt)

        #expect(throws: ArchiveFailure.self) {
            try writer.write([ArchiveEntry(path: "a.txt", source: source, isDirectory: false)], to: old) { _ in
                // The quit waits for the writing to stop, so it is on a thread of its own.
                Thread.detachNewThread { writer.abandonArchives() }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        #expect(try Data(contentsOf: old) == Data("old".utf8))
        #expect(try contents(of: folder.url) == ["a.txt", "a.zip"])
    }

    // MARK: - Where a moved file keeps a mark

    /// One that makes its archives in their place, as on an exFAT disk.
    private let inPlace = ZipArchiveWriter(timeZone: .gmt, isMadeInPlace: { _ in true })

    /// A new archive is in its place from the start, and nothing else is ever beside it.
    @Test func anArchiveMadeInItsPlaceIsWrittenThere() throws {
        let folder = try TemporaryFolder()
        let place = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data(repeating: 65, count: 3_000_000))

        var isThere = true
        try inPlace.write([ArchiveEntry(path: "a.txt", source: source, isDirectory: false)],
                          to: place.url.appendingPathComponent(nfd("회의.zip"))) { _ in
            isThere = isThere && (try? contents(of: place.url)) == ["회의.zip"]
        }

        #expect(isThere)
        #expect(try contents(of: place.url).count == 1)
        #expect(try run("/usr/bin/unzip", "-tqq", place.url.appendingPathComponent("회의.zip").path) == 0)
    }

    /// One that replaces a file leaves it alone until the archive is whole — and is a new file then, not a moved one.
    @Test func anArchiveMadeInItsPlaceReplacesWhatWasThereOnceItIsWhole() throws {
        let folder = try TemporaryFolder()
        let place = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data(repeating: 65, count: 3_000_000))
        let old = place.file(nfd("회의.zip"), contents: Data("old".utf8))

        var wasLeftAlone = true
        try inPlace.write([ArchiveEntry(path: "a.txt", source: source, isDirectory: false)], to: old) { _ in
            wasLeftAlone = wasLeftAlone && (try? Data(contentsOf: old)) == Data("old".utf8)
        }

        #expect(wasLeftAlone)
        #expect(try contents(of: place.url) == ["회의.zip"])
        #expect(try run("/usr/bin/unzip", "-tqq", place.url.appendingPathComponent("회의.zip").path) == 0)
    }

    /// Neither a failure, a cancel nor a quit leaves half an archive in its place, or takes away what was there.
    @Test(arguments: [false, true])
    func anArchiveMadeInItsPlaceLeavesNoHalf(replaces: Bool) async throws {
        let folder = try TemporaryFolder()
        let place = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data(repeating: 65, count: 3_000_000))
        let gone = folder.url.appendingPathComponent("gone.txt")
        let zip = place.url.appendingPathComponent("a.zip")
        if replaces { _ = place.file("a.zip", contents: Data("old".utf8)) }
        let entries = [ArchiveEntry(path: "a.txt", source: source, isDirectory: false)]
        func expectNothingChanged() throws {
            #expect(try contents(of: place.url) == (replaces ? ["a.zip"] : []))
            if replaces { #expect(try Data(contentsOf: zip) == Data("old".utf8)) }
        }

        #expect(throws: ArchiveFailure.self) {
            try inPlace.write(entries + [ArchiveEntry(path: "gone.txt", source: gone, isDirectory: false)],
                              to: zip) { _ in }
        }
        try expectNothingChanged()

        // Read whole and then gone: the failure comes with half of the archive written.
        let second = folder.file("b.txt", contents: Data("b".utf8))
        #expect(throws: ArchiveFailure.self) {
            try inPlace.write(entries + [ArchiveEntry(path: "b.txt", source: second, isDirectory: false)],
                              to: zip) { _ in try? FileManager.default.removeItem(at: second) }
        }
        try expectNothingChanged()

        let cancelled = inPlace
        let failure = await Task { () -> ArchiveFailure? in
            do throws(ArchiveFailure) {
                try cancelled.write(entries, to: zip) { _ in withUnsafeCurrentTask { $0?.cancel() } }
                return nil
            } catch {
                return error
            }
        }.value
        #expect(failure == .cancelled)
        try expectNothingChanged()

        let abandoned = ZipArchiveWriter(timeZone: .gmt, isMadeInPlace: { _ in true })
        #expect(throws: ArchiveFailure.self) {
            try abandoned.write(entries, to: zip) { _ in
                Thread.detachNewThread { abandoned.abandonArchives() }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }
        try expectNothingChanged()
    }

    /// The disks a moved file keeps its mark on, and an archive on one: a new one, and one that replaces it. Each is
    /// marked as a download when one is in it, and only then, and the disk has its name composed. A disk image,
    /// attached where the Finder doesn't show it.
    @Test(arguments: ["ExFAT", "MS-DOS FAT32"])
    func anArchiveOnADiskWhereMovedFilesKeepTheirMark(format: String) throws {
        let scratch = try TemporaryFolder()
        #expect(!DownloadMark.staysOnMovedItems(inFolderOf: scratch.url.appendingPathComponent("a.zip")))
        let image = scratch.url.appendingPathComponent("volume.dmg")
        let mount = scratch.url.appendingPathComponent("mount", isDirectory: true)
        try #require(try run("/usr/bin/hdiutil", "create", "-size", "40m", "-fs", format, "-volname", "JMKITTESTS",
                             image.path) == 0)
        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, image.path) == 0)
        var isAttached = true
        defer { if isAttached { _ = try? run("/usr/bin/hdiutil", "detach", "-force", mount.path) } }
        let zip = mount.appendingPathComponent(nfd("회의.zip"))
        #expect(DownloadMark.staysOnMovedItems(inFolderOf: zip))

        for (text, isDownload) in [("하나", true), ("둘", false), ("셋", true)] {
            let source = scratch.file("a.txt", contents: Data(text.utf8))
            if isDownload {
                let mark = Array("0083;66000000;Safari;8B0E3E9C-6C2F-4D55-9E0B-3A4C1C0F7A11".utf8)
                #expect(setxattr(source.path, "com.apple.quarantine", mark, mark.count, 0, 0) == 0)
            }
            try writer.write([ArchiveEntry(path: "a.txt", source: source, isDirectory: false)], to: zip) { _ in }

            let names = try FileSystemRepository().rawEntries(inDirectory: mount).map(\.rawName)
                .filter { !$0.hasPrefix(".") }
            #expect(names.count == 1)
            #expect((getxattr(zip.path, "com.apple.quarantine", nil, 0, 0, 0) > 0) == isDownload)
            let out = scratch.url.appendingPathComponent(text, isDirectory: true)
            #expect(try run("/usr/bin/ditto", "-x", "-k", zip.path, out.path) == 0)
            #expect(try Data(contentsOf: out.appendingPathComponent("a.txt")) == Data(text.utf8))
        }

        // What another app made under the composed name is replaced in its place too, not moved over.
        let finished = scratch.file("finished", contents: Data("finished".utf8))
        let made = open(mount.path + "/" + "문서.zip".precomposedStringWithCanonicalMapping, O_CREAT | O_WRONLY, 0o644)
        #expect(made >= 0 && close(made) == 0)
        #expect(writer.copy(finished.path, over: mount.path + "/" + nfd("문서.zip")))
        #expect(try Data(contentsOf: mount.appendingPathComponent(nfd("문서.zip"))) == Data("finished".utf8))

        // The image is the disk byte for byte, and both formats keep names in UTF-16.
        try #require(try run("/usr/bin/hdiutil", "detach", mount.path) == 0)
        isAttached = false
        let disk = try Data(contentsOf: image)
        #expect(try disk.range(of: #require("회의".data(using: .utf16LittleEndian))) != nil)
        #expect(try disk.range(of: #require(nfd("회의").data(using: .utf16LittleEndian))) == nil)
    }
}
