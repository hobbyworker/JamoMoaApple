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
}
