@testable import Domain
import Fakes
import Foundation
import Testing

/// What goes into an archive, and under which names.
struct CompressFilesUseCaseTests {
    private func nfd(_ text: String) -> String { text.decomposedStringWithCanonicalMapping }

    private struct SUT {
        let compress: CompressFilesUseCase
        let archive: RecordingArchive

        /// How many names read differently in the archive.
        @discardableResult
        func callAsFunction(_ paths: String..., to destination: String = "/out/a.zip") throws -> Int {
            try outcome(of: paths, to: destination).changedNames
        }

        func outcome(of paths: [String], to destination: String = "/out/a.zip") throws(ArchiveFailure) -> ArchiveOutcome {
            try compress(paths.map { URL(fileURLWithPath: $0) }, to: URL(fileURLWithPath: destination))
        }
    }

    private func makeSUT(_ fs: InMemoryFileSystem) -> SUT {
        let archive = RecordingArchive()
        return SUT(compress: CompressFilesUseCase(fileSystem: fs, archive: archive), archive: archive)
    }

    /// The exact scalars — `String ==` takes the two forms for the same.
    private func scalars(_ paths: [String]) -> [[Unicode.Scalar]] { paths.map { Array($0.unicodeScalars) } }

    @Test func aFolderGoesInWholeWithItsNamesComposed() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d/\(nfd("회의"))", isDirectory: true)
        fs.add("/d/\(nfd("회의"))/\(nfd("보고서")).txt")
        fs.add("/d/\(nfd("회의"))/빈 폴더", isDirectory: true)
        let sut = makeSUT(fs)

        let changed = try sut("/d/\(nfd("회의"))")

        #expect(scalars(sut.archive.paths) == scalars(["회의", "회의/보고서.txt", "회의/빈 폴더"]))
        #expect(sut.archive.archives[0].entries.map(\.isDirectory) == [true, false, true])
        #expect(changed == 0)   // composing a name doesn't change how it reads
        #expect(fs.exists("/d/\(nfd("회의"))/\(nfd("보고서")).txt"))   // on disk it stays as it was
    }

    /// A socket, a pipe or a device has no contents: it stays out wherever it is — in a folder, or handed over
    /// itself — and how many did is told. The names beside it are numbered as if it weren't there.
    @Test func whatHasNoContentsStaysOutAndIsCounted() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        fs.add("/d/a.txt")
        fs.add("/d/run.sock", isSpecialFile: true)
        fs.add("/d/in", isDirectory: true)
        fs.add("/d/in/pipe", isSpecialFile: true)
        fs.add("/e/a.txt", isSpecialFile: true)
        fs.add("/f/a.txt")
        let sut = makeSUT(fs)

        let outcome = try sut.outcome(of: ["/d", "/e/a.txt", "/f/a.txt"])

        #expect(sut.archive.paths == ["d", "d/a.txt", "d/in", "a.txt"])
        #expect(outcome == ArchiveOutcome(changedNames: 0, leftOut: 3))
    }

    /// With nothing but such files handed over, no archive is made — an empty one would say they went in.
    @Test func anArchiveOfNothingButWhatHasNoContentsIsNotMade() {
        let fs = InMemoryFileSystem()
        fs.add("/d/run.sock", isSpecialFile: true)
        fs.add("/d/pipe", isSpecialFile: true)
        let sut = makeSUT(fs)

        #expect(throws: ArchiveFailure.unreadable(path: "/d/run.sock", .hasNoContents)) {
            try sut.outcome(of: ["/d/run.sock", "/d/pipe"])
        }
        #expect(sut.archive.archives.isEmpty)
    }

    @Test func whatOnlyAMacUsesStaysOutUnlessHandedOverItself() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        for name in [".DS_Store", "._a.txt", "Icon\r", "a.txt", ".env"] { fs.add("/d/\(name)") }
        fs.add("/d/__MACOSX", isDirectory: true)
        fs.add("/d/__MACOSX/._a.txt")
        let sut = makeSUT(fs)

        try sut("/d")
        #expect(sut.archive.paths == ["d", "d/.env", "d/a.txt"])   // a hidden file is still the user's file

        try sut("/d/.DS_Store")
        #expect(sut.archive.paths == [".DS_Store"])
    }

    @Test func anAppKeepsTheNamesInsideItAndEverythingInIt() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        fs.add("/d/\(nfd("도구")).app", isDirectory: true)
        fs.add("/d/\(nfd("도구")).app/\(nfd("자원"))", isDirectory: true)
        fs.add("/d/\(nfd("도구")).app/\(nfd("자원"))/a:b")
        fs.add("/d/\(nfd("도구")).app/.DS_Store")
        let sut = makeSUT(fs)

        #expect(try sut("/d") == 0)
        #expect(scalars(sut.archive.paths) == scalars([
            "d", "d/도구.app", "d/도구.app/.DS_Store", "d/도구.app/\(nfd("자원"))", "d/도구.app/\(nfd("자원"))/a:b",
        ]))
    }

    @Test func charactersWindowsRefusesGiveWayAndAreCounted() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        // Finder shows the colon as a slash: "12/22 회의록".
        for name in ["12:22 회의록.txt", "질문?.txt", "끝 점.", "보통.txt"] { fs.add("/d/\(name)") }
        let sut = makeSUT(fs)

        #expect(try sut("/d") == 3)
        #expect(Set(sut.archive.paths) == ["d", "d/12_22 회의록.txt", "d/질문_.txt", "d/끝 점_", "d/보통.txt"])
    }

    @Test func namesThatComeOutTheSameAreNumbered() throws {
        let fs = InMemoryFileSystem()
        fs.add("/one/보고서.txt")
        fs.add("/two/\(nfd("보고서")).txt")
        fs.add("/d", isDirectory: true)
        fs.add("/d/a?.txt")
        fs.add("/d/a*.txt")
        let sut = makeSUT(fs)

        try sut("/one/보고서.txt", "/two/\(nfd("보고서")).txt", "/d")
        #expect(sut.archive.paths == ["보고서.txt", "보고서 2.txt", "d", "d/a_.txt", "d/a_ 2.txt"])
    }

    /// A name that is right as it is, or only has to be composed, isn't the one that gives way — whichever comes first.
    @Test func aNameThatIsRightAlreadyKeepsItsPlace() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        for name in ["a?.txt", "a_.txt", "\(nfd("질문"))?", "\(nfd("질문"))_"] { fs.add("/d/\(name)") }
        fs.add("/d/b?", isDirectory: true)
        fs.add("/d/b?/in.txt")
        fs.add("/d/b_", isDirectory: true)
        let sut = makeSUT(fs)

        #expect(try sut("/d") == 3)
        #expect(sut.archive.paths == ["d", "d/a_ 2.txt", "d/a_.txt", "d/b_ 2", "d/b_ 2/in.txt", "d/b_",
                                      "d/질문_ 2", "d/질문_"])
        try sut("/d/a?.txt", "/d/a_.txt")
        #expect(sut.archive.paths == ["a_ 2.txt", "a_.txt"])
    }

    /// To Windows two names that differ only in case are one: what gets a new name keeps clear of both, and so do files
    /// from two folders. What one folder holds apart stays as it is there.
    @Test func namesThatDifferOnlyInCaseAreOneToWindows() throws {
        let fs = InMemoryFileSystem()
        for folder in ["/d", "/e"] { fs.add(folder, isDirectory: true) }
        for path in ["/d/Memo?.txt", "/d/memo_.txt", "/d/READ.txt", "/d/read.txt", "/e/Read.txt"] { fs.add(path) }
        let sut = makeSUT(fs)

        try sut("/d")
        #expect(sut.archive.paths == ["d", "d/Memo_ 2.txt", "d/READ.txt", "d/memo_.txt", "d/read.txt"])
        try sut("/d/READ.txt", "/e/Read.txt")
        #expect(sut.archive.paths == ["READ.txt", "Read 2.txt"])
    }

    /// Windows keeps some names for devices, whatever their case and extension.
    @Test func namesWindowsKeepsForDevicesGiveWay() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        for name in ["CON", "aux.txt", "nul.tar.gz", "Com1.log", "lpt9", "com¹", "prn .txt"] { fs.add("/d/\(name)") }
        for name in ["console.txt", "com.txt", "com0", "com10.txt", "a.con", "auxiliary"] { fs.add("/d/\(name)") }
        let sut = makeSUT(fs)

        #expect(try sut("/d") == 7)
        #expect(Set(sut.archive.paths.dropFirst()) == Set([
            "CON_", "aux_.txt", "nul_.tar.gz", "Com1_.log", "lpt9_", "com¹_", "prn _.txt",
            "console.txt", "com.txt", "com0", "com10.txt", "a.con", "auxiliary",
        ].map { "d/" + $0 }))
    }

    /// The old archive is the same file whichever case its name is told in — on a disk that finds a name in any case —
    /// and stays in where it isn't: another file of that name in another folder, or one the disk tells apart.
    @Test func theArchiveItReplacesIsKnownByTheFileNotItsName() throws {
        let fs = InMemoryFileSystem()
        for folder in ["/d", "/d/in", "/e"] { fs.add(folder, isDirectory: true) }
        for file in ["/d/Backup.zip", "/d/in/backup.zip", "/d/a.txt"] { fs.add(file) }
        let sut = makeSUT(fs)

        try sut("/d", to: "/d/backup.zip")              // told apart here: a new file beside the old one
        #expect(sut.archive.paths == ["d", "d/Backup.zip", "d/a.txt", "d/in", "d/in/backup.zip"])
        fs.ignoresCase = true
        try sut("/d", to: "/D/backup.zip")
        #expect(sut.archive.paths == ["d", "d/a.txt", "d/in", "d/in/backup.zip"])
    }

    @Test func theArchiveItReplacesStaysOut() throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        fs.add("/d/a.txt")
        fs.add("/d/d.zip")
        let sut = makeSUT(fs)

        try sut("/d", to: "/d/d.zip")
        #expect(sut.archive.paths == ["d", "d/a.txt"])
    }

    @Test func whatCannotBeReadStopsItAndNothingIsWritten() {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        fs.add("/d/locked", isDirectory: true)
        fs.failListing(of: "/d/locked")
        let sut = makeSUT(fs)

        #expect(throws: ArchiveFailure.unreadable(path: "/d/locked", .fake(.fileReadNoPermission))) {
            try sut("/d")
        }
        #expect(throws: ArchiveFailure.unreadable(path: "/gone", .fake(.fileNoSuchFile))) { try sut("/gone") }
        #expect(sut.archive.archives.isEmpty)
    }

    @Test func theSuggestedNameIsTheItemsOwnAndNeverAFileGoingIn() {
        let fs = InMemoryFileSystem()
        fs.add("/d/\(nfd("회의")) 1.2", isDirectory: true)
        fs.add("/d/\(nfd("보고서")).txt")
        fs.add("/d/묶음.zip")
        let compress = makeSUT(fs).compress
        func name(_ paths: String...) -> String {
            compress.suggestedName(for: paths.map { URL(fileURLWithPath: $0) }, several: "아카이브")
        }

        #expect(scalars([name("/d/\(nfd("회의")) 1.2")]) == scalars(["회의 1.2.zip"]))
        #expect(scalars([name("/d/\(nfd("보고서")).txt")]) == scalars(["보고서.zip"]))
        #expect(name("/d/묶음.zip") == "묶음 2.zip")
        #expect(name("/d/\(nfd("회의")) 1.2", "/d/묶음.zip") == "아카이브.zip")
    }

    @Test func onlyTheOutermostOfTheChosenItemsAreTaken() {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        fs.add("/d/in", isDirectory: true)
        fs.add("/d/in/a.txt")
        fs.add("/d/in/b.txt")
        fs.add("/dd.txt")
        let plan = BuildNormalizationPlanUseCase(fileSystem: fs, newID: SequentialIDs().source)(
            ["/d", "/dd.txt"].map { URL(fileURLWithPath: $0) })
        func outermost(_ paths: Set<String>) -> [String] {
            plan.outermostItems(among: Set(plan.items.filter { paths.contains($0.url.path) }.map(\.id))).map(\.url.path)
        }

        #expect(outermost(["/d", "/d/in", "/d/in/a.txt", "/d/in/b.txt", "/dd.txt"]) == ["/d", "/dd.txt"])
        #expect(outermost(["/d/in", "/d/in/a.txt"]) == ["/d/in"])
        #expect(outermost(["/d/in/a.txt", "/d/in/b.txt"]) == ["/d/in/a.txt", "/d/in/b.txt"])
    }
}
