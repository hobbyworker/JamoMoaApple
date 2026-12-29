import Darwin
@testable import DataLayer
import Domain
import Foundation
import Testing

/// Copies, chosen files, metadata and scoped access against a real folder.
@Suite(.timeLimit(.minutes(1)))
struct FileServicesTests {
    @Test func copiesAFile() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("hello".utf8))
        let destination = folder.url.appendingPathComponent("b.txt")

        try FileManagerCopier().copyItem(at: source, to: destination)

        #expect(try Data(contentsOf: destination) == Data("hello".utf8))
    }

    @Test func chosenFilesWriteAndRead() throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent("settings.plist")

        try ChosenFiles().write(Data([1, 2, 3]), to: file)

        #expect(try ChosenFiles().read(from: file) == Data([1, 2, 3]))
    }

    /// The file that was there gives way to the new one, or stays as it was — and nothing else is left in its folder.
    @Test func aChosenFileIsReplacedWholeOrNotAtAll() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("settings.plist", contents: Data("old".utf8))

        try ChosenFiles().write(Data("new".utf8), to: file)
        #expect(try Data(contentsOf: file) == Data("new".utf8))

        chmod(folder.url.path, 0o555)
        defer { chmod(folder.url.path, 0o755) }
        #expect(throws: FileFailure.self) { try ChosenFiles().write(Data("newer".utf8), to: file) }
        #expect(try Data(contentsOf: file) == Data("new".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["settings.plist"])
    }

    @Test func aFileIsWrittenOnceAllOfItIsThere() throws {
        let folder = try TemporaryFolder()
        let path = folder.url.path + "/a.bin"
        func written(_ bytes: [UInt8]) -> Int32 {
            let descriptor = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
            #expect(Darwin.write(descriptor, bytes, bytes.count) == bytes.count)
            return descriptor
        }

        #expect(WrittenFile.close(written([1, 2, 3]), at: path, length: 3) == nil)
        #expect(try Data(contentsOf: URL(fileURLWithPath: path)) == Data([1, 2, 3]))

        // What was written is not what is there.
        let descriptor = written([1, 2, 3])
        unlink(path)
        _ = folder.file("a.bin", contents: Data())
        #expect(WrittenFile.close(descriptor, at: path, length: 3) == EIO)
        // A refusal is passed on.
        #expect(WrittenFile.close(open(path, O_RDONLY), at: path, length: 3) == EINVAL)
    }

    @Test func metadataOfAFileAndOfNothing() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("five.txt", contents: Data("12345".utf8))
        let reader = ResourceValuesMetadataReader()

        let metadata = try #require(reader.metadata(of: file))
        #expect(metadata.size == 5)
        #expect(metadata.kind != nil)
        #expect(metadata.modified != nil)
        #expect(reader.metadata(of: folder.url.appendingPathComponent("missing")) == nil)
    }

    @Test func aURLWithoutAScopeGrantsNothingAndEndsQuietly() throws {
        let folder = try TemporaryFolder()
        let token = SecurityScopedAccess().begin(folder.url)
        token.end()
        token.end()
    }

    /// Not over what is there already — which stays as it is.
    @Test func aCopyReplacesNothing() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("new".utf8))
        let there = folder.file("b.txt", contents: Data("old".utf8))

        #expect {
            try FileManagerCopier().copyItem(at: source, to: there)
        } throws: { ($0 as? FileFailure)?.cause == .nameIsTaken }
        #expect(try Data(contentsOf: there) == Data("old".utf8))
    }

    /// A copy that fails halfway is taken away, the locked files in it too: half a folder looks like the whole one.
    @Test func aCopyThatFailsHalfwayLeavesNothing() throws {
        let folder = try TemporaryFolder()
        let source = folder.url.appendingPathComponent("box", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        for name in ["a", "b", "c", "d"] {
            FileManager.default.createFile(atPath: source.path + "/" + name, contents: Data("x".utf8))
        }
        #expect(chflags(source.path + "/a", UInt32(UF_IMMUTABLE)) == 0)
        #expect(chmod(source.path + "/d", 0) == 0)
        defer { chflags(source.path + "/a", 0) }
        let destination = folder.url.appendingPathComponent("copy")

        #expect(throws: FileFailure.self) { try FileManagerCopier().copyItem(at: source, to: destination) }

        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: source.path).count == 4)
    }

    /// What was copied goes, whatever protects it: a lock, a folder nobody may write in, an access list against deleting.
    @Test func whatIsProtectedIsTakenAwayToo() throws {
        let folder = try TemporaryFolder()
        let half = folder.url.appendingPathComponent("half", isDirectory: true).path
        for box in ["", "/shut", "/shut/deeper", "/listed"] {
            #expect(mkdir(half + box, 0o755) == 0)
            #expect(FileManager.default.createFile(atPath: half + box + "/한.txt", contents: Data("x".utf8)))
        }
        #expect(chflags(half + "/한.txt", UInt32(UF_IMMUTABLE)) == 0)
        for path in [half + "/listed/한.txt", half + "/listed"] {
            let list = try #require(acl_from_text("!#acl 1\ngroup:ABCDEFAB-CDEF-ABCD-EFAB-CDEF0000000C:everyone:12:deny:delete\n"))
            defer { acl_free(UnsafeMutableRawPointer(list)) }
            #expect(acl_set_file(path, ACL_TYPE_EXTENDED, list) == 0)
        }
        #expect(chmod(half + "/shut/deeper", 0) == 0 && chmod(half + "/shut", 0o555) == 0)
        #expect((try? FileManager.default.removeItem(atPath: half)) == nil)

        UnfinishedItems.remove(URL(fileURLWithPath: half))

        #expect(!FileManager.default.fileExists(atPath: half))
    }

    /// Once the copies are to end nothing is copied any more, and what was being written is gone.
    @Test func copiesThatAreAbandonedLeaveNothing() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("hello".utf8))
        let copier = FileManagerCopier()

        copier.abandonCopies()

        let destination = folder.url.appendingPathComponent("b.txt")
        #expect(throws: FileFailure.self) { try copier.copyItem(at: source, to: destination) }
        #expect(!FileManager.default.fileExists(atPath: destination.path))

        let items = UnfinishedItems()
        let half = folder.file("half.txt"), whole = folder.file("whole.txt")
        #expect(chflags(half.path, UInt32(UF_IMMUTABLE)) == 0)
        #expect(items.begin(half) && items.begin(whole))
        items.finish(whole)
        items.end(patience: 0)
        #expect(items.hasEnded && !items.begin(whole))
        #expect(!FileManager.default.fileExists(atPath: half.path))
        #expect(FileManager.default.fileExists(atPath: whole.path))
    }

    /// A quit waits for what writes an item to stop: a network volume keeps a file that is open, and its folder.
    @Test func endingWaitsForWhatIsBeingWritten() async throws {
        let folder = try TemporaryFolder()
        let half = folder.file("half.txt")
        let items = UnfinishedItems()
        #expect(items.begin(half))
        let writing = Task.detached {
            while !items.hasEnded { await Task.yield() }
            UnfinishedItems.remove(half)
            items.finish(half)
        }

        items.end(patience: 60)

        #expect(!FileManager.default.fileExists(atPath: half.path))
        await writing.value
    }

    /// A folder is copied whole — the folders nobody may write in, the links, the dates and what is attached to a file —
    /// and what has no contents to copy is passed over.
    @Test func aFolderIsCopiedWithAllItHas() throws {
        let folder = try TemporaryFolder()
        let source = folder.url.appendingPathComponent("box", isDirectory: true)
        let shut = source.appendingPathComponent("shut", isDirectory: true)
        try FileManager.default.createDirectory(at: shut, withIntermediateDirectories: true)
        #expect(FileManager.default.createFile(atPath: shut.path + "/a", contents: Data("in".utf8)))
        // By the bytes: a name that is composed stays composed.
        #expect(rename(shut.path + "/a", shut.path + "/한글.txt") == 0)
        let old = timeval(tv_sec: 1_577_901_840, tv_usec: 0)
        #expect(utimes(shut.path + "/한글.txt", [old, old]) == 0)
        #expect(setxattr(shut.path + "/한글.txt", "user.note", "hi", 2, 0, 0) == 0)
        #expect(symlink("nowhere", source.path + "/link") == 0)
        #expect(mkfifo(source.path + "/pipe", 0o644) == 0)
        #expect(utimes(shut.path, [old, old]) == 0 && chmod(shut.path, 0o555) == 0)
        let copy = folder.url.appendingPathComponent("copy", isDirectory: true)
        defer { for box in [source, copy] { chmod(box.path + "/shut", 0o755) } }

        try FileManagerCopier().copyItem(at: source, to: copy)

        #expect(try FileManager.default.contentsOfDirectory(atPath: copy.path).sorted() == ["link", "shut"])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: copy.path + "/link") == "nowhere")
        #expect(try Data(contentsOf: copy.appendingPathComponent("shut/한글.txt")) == Data("in".utf8))
        let names = try FileSystemRepository().rawEntries(inDirectory: copy.appendingPathComponent("shut")).map(\.rawName)
        #expect(names.map { Array($0.utf8) } == [Array("한글.txt".utf8)])
        #expect(getxattr(copy.path + "/shut/한글.txt", "user.note", nil, 0, 0, 0) == 2)
        var info = stat()
        #expect(lstat(copy.path + "/shut", &info) == 0 && info.st_mode & 0o777 == 0o555)
        #expect(info.st_mtimespec.tv_sec == old.tv_sec)
        #expect(lstat(copy.path + "/shut/한글.txt", &info) == 0 && info.st_mtimespec.tv_sec == old.tv_sec)
        #expect(throws: FileFailure.self) {
            try FileManagerCopier().copyItem(at: source.appendingPathComponent("pipe"),
                                             to: folder.url.appendingPathComponent("pipe"))
        }
    }

    /// The whole of it: a folder on this disk isn't copied into itself, by whatever way it is reached.
    @Test func aFolderIsKnownInItselfHoweverItIsReached() throws {
        let folder = try TemporaryFolder()
        let box = folder.url.appendingPathComponent("한글.box", isDirectory: true)
        let inner = box.appendingPathComponent("in", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let way = folder.url.appendingPathComponent("way")
        #expect(symlink(inner.path, way.path) == 0)
        let repository = FileSystemRepository()

        #expect(repository.isInside(box, folder: box))
        #expect(repository.isInside(inner, folder: box))
        #expect(repository.isInside(way, folder: box))
        #expect(repository.isInside(box, folder: URL(fileURLWithPath: "/")))
        #expect(!repository.isInside(box, folder: inner))
        #expect(!repository.isInside(folder.url, folder: box))

        let outcome = CopyIntoFolderUseCase(fileSystem: repository, copier: FileManagerCopier())([box], into: way)
        #expect(outcome.failures.map(\.failure.cause) == [.goesIntoItself])
        #expect(try FileManager.default.contentsOfDirectory(atPath: inner.path).isEmpty)
    }

    /// One file under two names, two files alike, and nothing at all.
    @Test func theSameItemIsKnownByMoreThanItsName() throws {
        let folder = try TemporaryFolder()
        let one = folder.file("a.zip"), other = folder.file("b.zip")
        let twin = folder.url.appendingPathComponent("c.zip")
        #expect(link(one.path, twin.path) == 0)
        let repository = FileSystemRepository()

        #expect(repository.isSameItem(one, one) && repository.isSameItem(one, twin))
        #expect(!repository.isSameItem(one, other))
        #expect(!repository.isSameItem(one, folder.url.appendingPathComponent("none")))
    }
}
