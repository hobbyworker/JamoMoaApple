import Darwin
@testable import DataLayer
import Domain
import Foundation
import os
import Testing

/// The mark macOS keeps on a downloaded file, across a rename that takes it away — as macOS does to what a sandboxed
/// app with `com.apple.security.files.user-selected.executable` renames.
@Suite(.timeLimit(.minutes(1)))
struct DownloadMarkTests {
    private static let attribute = "com.apple.quarantine"
    private static let event = "8B0E3E9C-6C2F-4D55-9E0B-3A4C1C0F7A11"
    private let nfc = "한글".precomposedStringWithCanonicalMapping
    private var nfd: String { nfc.decomposedStringWithCanonicalMapping }

    /// A repository whose rename leaves the item without its mark.
    private let repository = FileSystemRepository(renameExclusively: { old, new in
        guard renamex_np(old, new, UInt32(RENAME_EXCL)) == 0 else { return -1 }
        removexattr(new, attribute, XATTR_NOFOLLOW)
        return 0
    })

    private func mark(_ url: URL, _ flags: String) {
        let value = Array("\(flags);66000000;Safari;\(Self.event)".utf8)
        #expect(setxattr(url.path, Self.attribute, value, value.count, 0, XATTR_NOFOLLOW) == 0)
    }

    private func mark(of url: URL) -> String? {
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = getxattr(url.path, Self.attribute, &buffer, buffer.count, 0, XATTR_NOFOLLOW)
        return count < 0 ? nil : String(decoding: buffer[..<count], as: UTF8.self)
    }

    /// The flags of a mark that still asks for a check: a download (`0x01`), not approved (`0x40`).
    private func asksForACheck(_ mark: String?) -> Bool {
        guard let mark, let flags = UInt32(mark.prefix { $0 != ";" }, radix: 16) else { return false }
        return flags & 0x01 != 0 && flags & 0x40 == 0
    }

    @Test(arguments: ["0083", "0081", "0181", "0381"])
    func aDownloadKeepsItsMark(flags: String) throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).command")
        mark(file, flags)

        try repository.rename("\(nfd).command", in: folder.url, to: "\(nfc).command")

        let after = mark(of: file)
        #expect(asksForACheck(after))
        #expect(after?.hasSuffix(Self.event) == true)
    }

    /// Nothing of the item but its mark is written: not its contents, permissions, date or other attributes.
    @Test func nothingElseOfTheItemChanges() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).command")
        try Data("echo hi".utf8).write(to: file)
        mark(file, "0083")
        #expect(setxattr(file.path, "user.tag", "red", 3, 0, 0) == 0)
        #expect(chmod(file.path, 0o750) == 0)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)],
                                              ofItemAtPath: file.path)

        try repository.rename("\(nfd).command", in: folder.url, to: "\(nfc).command")

        #expect(try Data(contentsOf: file) == Data("echo hi".utf8))
        #expect(getxattr(file.path, "user.tag", nil, 0, 0, 0) == 3)
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o750)
        #expect(attributes[.modificationDate] as? Date == Date(timeIntervalSince1970: 1_000))
    }

    @Test func aFolderKeepsItsMark() throws {
        let folder = try TemporaryFolder()
        let inner = folder.url.appendingPathComponent(nfd)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: false)
        try Data("in".utf8).write(to: inner.appendingPathComponent("in.txt"))
        mark(inner, "0081")

        try repository.rename(nfd, in: folder.url, to: nfc)

        #expect(asksForACheck(mark(of: inner)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: inner.path) == ["in.txt"])
    }

    /// A file that can't be written keeps its mark as well.
    @Test func aReadOnlyDownloadKeepsItsMark() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).command")
        mark(file, "0083")
        #expect(chmod(file.path, 0o444) == 0)

        try repository.rename("\(nfd).command", in: folder.url, to: "\(nfc).command")

        #expect(asksForACheck(mark(of: file)))
    }

    /// One the user has let open asks for nothing more, and one that had no mark gets none.
    @Test func nothingIsMarkedThatAskedForNoCheck() throws {
        let folder = try TemporaryFolder()
        let approved = folder.file("\(nfd)-approved.command"), own = folder.file("\(nfd)-own.command")
        mark(approved, "00c1")

        try repository.rename("\(nfd)-approved.command", in: folder.url, to: "\(nfc)-approved.command")
        try repository.rename("\(nfd)-own.command", in: folder.url, to: "\(nfc)-own.command")

        #expect(mark(of: approved) == nil)
        #expect(mark(of: own) == nil)
    }

    /// A mark the rename left is left alone — with the app that made it still named.
    @Test func aMarkThatStaysIsNotWrittenAgain() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).command")
        mark(file, "0083")
        let before = mark(of: file)

        try FileSystemRepository().rename("\(nfd).command", in: folder.url, to: "\(nfc).command")

        #expect(mark(of: file) == before)
    }

    /// A link has no say over the mark of what it leads to.
    @Test func aLinkIsNotMarkedForItsTarget() throws {
        let folder = try TemporaryFolder()
        let target = folder.file("target.command")
        mark(target, "0083")
        let before = mark(of: target)
        let link = folder.url.path + "/\(nfd)"
        #expect(symlink("target.command", link) == 0)

        try repository.rename(nfd, in: folder.url, to: nfc)

        #expect(getxattr(link, Self.attribute, nil, 0, 0, XATTR_NOFOLLOW) == -1)
        #expect(mark(of: target) == before)
    }

    /// An archive with a download in it is marked like it; one without isn't, nor one of what the user has let open.
    @Test(arguments: [("0083", true), ("00c1", false), (nil, false)])
    func anArchiveOfADownloadIsMarked(flags: String?, isMarked: Bool) throws {
        let folder = try TemporaryFolder()
        let own = folder.file("own.txt"), other = folder.file("other.command")
        if let flags { mark(other, flags) }
        let zip = folder.url.appendingPathComponent("a.zip")

        try ZipArchiveWriter(timeZone: .gmt).write(
            [own, other].map { ArchiveEntry(path: $0.lastPathComponent, source: $0, isDirectory: false) }, to: zip) { _ in }

        #expect(asksForACheck(mark(of: zip)) == isMarked)
        #expect((mark(of: zip) != nil) == isMarked)
    }

    /// Where the mark can't be put back, the rename is undone: what failed is as it was.
    @Test func aMarkThatCannotBePutBackUndoesTheRename() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).command")
        mark(file, "0083")
        let composed = nfc + ".command"
        let losing = FileSystemRepository(
            renameExclusively: { old, new in
                guard renamex_np(old, new, UInt32(RENAME_EXCL)) == 0 else { return -1 }
                removexattr(new, Self.attribute, XATTR_NOFOLLOW)
                return 0
            },
            putBack: { mark, path throws(FileFailure) in
                guard !path.utf8.reversed().starts(with: composed.utf8.reversed()) else {
                    throw FileFailure(systemError: CocoaError(.fileWriteNoPermission))
                }
                try mark.putBack(at: path)
            })

        #expect {
            try losing.rename("\(nfd).command", in: folder.url, to: composed)
        } throws: { ($0 as? FileFailure)?.cause == .losesDownloadMark }

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).map { Array($0.utf8) }
            == [Array("\(nfd).command".utf8)])
        #expect(asksForACheck(mark(of: file)))
    }

    /// Where the mark can't be put back at all the rename is undone once, and that is the end of it.
    @Test func aMarkThatCannotBePutBackAnywhereIsToldToo() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).command")
        mark(file, "0083")
        let renames = OSAllocatedUnfairLock(initialState: 0)
        let losing = FileSystemRepository(
            renameExclusively: { old, new in
                renames.withLock { $0 += 1 }
                return renamex_np(old, new, UInt32(RENAME_EXCL))
            },
            putBack: { _, _ throws(FileFailure) in throw FileFailure(posixCode: EIO) })

        #expect {
            try losing.rename("\(nfd).command", in: folder.url, to: "\(nfc).command")
        } throws: { ($0 as? FileFailure)?.cause == .losesDownloadMark }

        #expect(renames.withLock(\.self) == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).map { Array($0.utf8) }
            == [Array("\(nfd).command".utf8)])
    }

    /// Once the renames are to end nothing is renamed any more.
    @Test func noRenameBeginsOnceTheyAreToEnd() throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt")
        let repository = FileSystemRepository()

        repository.endRenames()

        #expect(throws: FileFailure.self) { try repository.rename("\(nfd).txt", in: folder.url, to: "\(nfc).txt") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).map { Array($0.utf8) }
            == [Array("\(nfd).txt".utf8)])
    }

    /// Ending the renames waits for the one under way — with the mark that goes with it.
    @Test func aRenameUnderWayIsFinishedFirst() async throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).command")
        mark(file, "0083")
        let begun = DispatchSemaphore(value: 0)
        let slow = FileSystemRepository(renameExclusively: { old, new in
            guard renamex_np(old, new, UInt32(RENAME_EXCL)) == 0 else { return -1 }
            removexattr(new, Self.attribute, XATTR_NOFOLLOW)
            begun.signal()
            usleep(200_000)
            return 0
        })
        let old = "\(nfd).command", new = "\(nfc).command", place = folder.url
        let rename = Task.detached { try slow.rename(old, in: place, to: new) }
        // Ten seconds at most: a rename that never begins fails the test instead of hanging it.
        let hasBegun = await withCheckedContinuation { done in
            DispatchQueue.global().async {
                done.resume(returning: begun.wait(timeout: .now() + .seconds(10)) == .success)
            }
        }
        #expect(hasBegun)

        slow.endRenames()

        #expect(asksForACheck(mark(of: file)))
        try await rename.value
    }

    /// An item gone meanwhile is told as gone.
    @Test func anItemThatIsGoneIsAFailure() throws {
        let folder = try TemporaryFolder()
        mark(folder.file("\(nfd).command"), "0083")
        let losing = FileSystemRepository(renameExclusively: { old, _ in unlink(old) })

        #expect(throws: FileFailure.self) {
            try losing.rename("\(nfd).command", in: folder.url, to: "\(nfc).command")
        }
    }
}
