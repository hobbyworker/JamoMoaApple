import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// One archive at a time: requested, asked about, made — and told how it ended.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct FileCompressionTests {
    private struct SUT {
        let compression: FileCompression
        let archive: RecordingArchive
        let access: FakeScopedAccess
        let finder: RecordingFinder
    }

    private let place = URL(fileURLWithPath: "/out/a.zip")

    private func makeSUT(_ archive: RecordingArchive = RecordingArchive()) -> SUT {
        let fs = InMemoryFileSystem()
        for name in ["a.txt", "b?.txt"] { fs.add("/d/\(name)") }
        fs.add("/d/run.sock", isSpecialFile: true)
        let access = FakeScopedAccess()
        let finder = RecordingFinder()
        return SUT(compression: FileCompression(compress: CompressFilesUseCase(fileSystem: fs, archive: archive),
                                                holdAccess: HoldAccessUseCase(access: access),
                                                revealFiles: RevealFilesUseCase(revealer: finder)),
                   archive: archive, access: access, finder: finder)
    }

    private func file(_ name: String) -> URL { URL(fileURLWithPath: "/d/\(name)") }

    @Test func aRequestIsAskedAboutThenMade() async throws {
        let sut = makeSUT()
        var lines: [DeveloperLogLine] = []
        sut.compression.developerLog = { lines += $0() }
        #expect(!sut.compression.isReadyToAsk)

        sut.compression.request([file("a.txt"), file("b?.txt")])
        let source = try #require(sut.compression.nextToAsk())
        #expect(source.folder?.path == "/d")
        #expect(sut.compression.suggestedName(for: source, several: "묶음") == "묶음.zip")
        #expect(sut.compression.archiveExtension == "zip")      // the kind of file a place is asked for

        sut.compression.answer(place, for: source)
        #expect(sut.compression.phase == .running(archiveName: "a.zip", percent: 0))
        await waitUntil { !sut.compression.isRunning }

        #expect(sut.compression.phase == .finished(archiveName: "a.zip", changedNames: 1, leftOut: 0))
        #expect(sut.archive.paths == ["a.txt", "b_.txt"])
        #expect(lines == [.compressed(path: "/out/a.zip")])
        #expect(sut.access.heldPaths.isEmpty)

        sut.compression.revealArchive()
        #expect(sut.finder.reveals == [[place]])
        sut.compression.dismiss()
        #expect(sut.compression.phase == .idle)
    }

    /// The list's own entries don't offer to compress while an archive is being made; they do before and after.
    @Test func theListOffersToCompressOnlyWhileNoArchiveIsBeingMade() async throws {
        let archive = RecordingArchive()
        archive.runsUntilCancelled = true
        let sut = makeSUT(archive)
        #expect(sut.compression.offersToCompress)

        sut.compression.request([file("a.txt")])
        #expect(sut.compression.offersToCompress)          // asked about, not yet being made
        sut.compression.answer(place, for: try #require(sut.compression.nextToAsk()))
        #expect(!sut.compression.offersToCompress)

        sut.compression.stop()
        await waitUntil { !sut.compression.isRunning }
        #expect(sut.compression.offersToCompress)
    }

    @Test func requestsWaitTheirTurn() async throws {
        let archive = RecordingArchive()
        archive.runsUntilCancelled = true
        let sut = makeSUT(archive)
        sut.compression.request([file("a.txt")])
        sut.compression.request([file("b?.txt")])

        let first = try #require(sut.compression.nextToAsk())
        #expect(sut.compression.nextToAsk() == nil)   // the user is being asked
        sut.compression.answer(place, for: first)
        #expect(sut.compression.nextToAsk() == nil)   // it is being made
        #expect(sut.access.heldPaths == ["/d/a.txt"])

        sut.compression.stop()
        await waitUntil { !sut.compression.isRunning }
        #expect(sut.compression.phase == .idle)
        #expect(archive.archives.isEmpty)

        let second = try #require(sut.compression.nextToAsk())
        #expect(second.files == [file("b?.txt")])
        sut.compression.answer(nil, for: second)   // the user would rather not
        #expect(sut.compression.phase == .idle)
        #expect(!sut.compression.isReadyToAsk)
    }

    @Test func aFailureTellsWhatCouldNotBeRead() async throws {
        let sut = makeSUT()
        var lines: [DeveloperLogLine] = []
        sut.compression.developerLog = { lines += $0() }
        sut.compression.request([file("gone.txt")])
        sut.compression.answer(place, for: try #require(sut.compression.nextToAsk()))
        await waitUntil { !sut.compression.isRunning }

        let reason = FailureReason(.fake(.fileNoSuchFile))
        #expect(sut.compression.phase == .failed(archiveName: "a.zip", path: "/d/gone.txt", reason: reason))
        #expect(lines == [.compressFailed(path: "/d/gone.txt", reason: reason)])
    }

    @Test func aFailureToWriteNamesTheArchive() async throws {
        let archive = RecordingArchive()
        archive.failure = .unwritable(.fake(.fileWriteOutOfSpace))
        let sut = makeSUT(archive)
        sut.compression.request([file("a.txt")])
        sut.compression.answer(place, for: try #require(sut.compression.nextToAsk()))
        await waitUntil { !sut.compression.isRunning }

        #expect(sut.compression.phase == .failed(archiveName: "a.zip", path: nil,
                                                 reason: FailureReason(.fake(.fileWriteOutOfSpace))))
    }

    /// The archive is told by the name Finder shows it with; the log keeps its path as it is on disk.
    @Test func theArchiveIsToldAsFinderShowsIt() async throws {
        let sut = makeSUT()
        var lines: [DeveloperLogLine] = []
        sut.compression.developerLog = { lines += $0() }
        sut.compression.request([file("a.txt")])
        let place = URL(fileURLWithPath: "/out/비율 16:9.zip")
        sut.compression.answer(place, for: try #require(sut.compression.nextToAsk()))
        #expect(sut.compression.phase == .running(archiveName: "비율 16/9.zip", percent: 0))
        await waitUntil { !sut.compression.isRunning }

        #expect(sut.compression.phase == .finished(archiveName: "비율 16/9.zip", changedNames: 0, leftOut: 0))
        #expect(sut.archive.archives.map(\.url.path) == ["/out/비율 16:9.zip"])
        #expect(lines == [.compressed(path: "/out/비율 16:9.zip")])
    }

    /// A failure names the archive the same way, and what couldn't be read by its path.
    @Test func aFailureTellsTheArchiveAsFinderShowsIt() async throws {
        let sut = makeSUT()
        sut.compression.request([file("16:9.txt")])
        sut.compression.answer(URL(fileURLWithPath: "/out/16:9.zip"), for: try #require(sut.compression.nextToAsk()))
        await waitUntil { !sut.compression.isRunning }

        #expect(sut.compression.phase == .failed(archiveName: "16/9.zip", path: "/d/16:9.txt",
                                                 reason: FailureReason(.fake(.fileNoSuchFile))))
    }

    /// A socket among what is compressed isn't in the archive, and the result says how many weren't; with nothing
    /// else to compress, no archive is made and the reason is the app's own.
    @Test func whatHasNoContentsIsToldNotDroppedQuietly() async throws {
        let sut = makeSUT()
        sut.compression.request([file("a.txt"), file("run.sock")])
        sut.compression.answer(place, for: try #require(sut.compression.nextToAsk()))
        await waitUntil { !sut.compression.isRunning }
        #expect(sut.compression.phase == .finished(archiveName: "a.zip", changedNames: 0, leftOut: 1))
        #expect(sut.archive.paths == ["a.txt"])

        sut.compression.dismiss()
        sut.compression.request([file("run.sock")])
        sut.compression.answer(place, for: try #require(sut.compression.nextToAsk()))
        await waitUntil { !sut.compression.isRunning }
        guard case .failed(let name, let path, let reason) = sut.compression.phase else {
            Issue.record("an archive of nothing was made")
            return
        }
        #expect(name == "a.zip" && path == "/d/run.sock")
        #expect(reason.cause == .hasNoContents)
        #expect(sut.archive.archives.count == 1)
    }

    @Test func progressIsTold() async throws {
        let archive = RecordingArchive()
        archive.shares = [0.25, 0.5]
        archive.runsUntilCancelled = true
        let sut = makeSUT(archive)
        sut.compression.request([file("a.txt")])
        sut.compression.answer(place, for: try #require(sut.compression.nextToAsk()))
        await waitUntil { sut.compression.phase == .running(archiveName: "a.zip", percent: 50) }

        #expect(sut.compression.phase == .running(archiveName: "a.zip", percent: 50))
        sut.compression.stop()
        await waitUntil { !sut.compression.isRunning }
    }
}
