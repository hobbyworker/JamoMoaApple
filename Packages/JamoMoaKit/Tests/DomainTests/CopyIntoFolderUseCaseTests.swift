@testable import Domain
import Fakes
import Foundation
import Testing

/// Copying dropped items into a folder under names it doesn't hold yet.
struct CopyIntoFolderUseCaseTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    @Test func availableNamePicksFinderStyleSuffixes() {
        typealias Sut = CopyIntoFolderUseCase
        #expect(Sut.availableName("a.txt", isDirectory: false, existing: []) == "a.txt")
        #expect(Sut.availableName("a.txt", isDirectory: false, existing: ["a.txt"]) == "a 2.txt")
        #expect(Sut.availableName("a.txt", isDirectory: false, existing: ["a.txt", "a 2.txt"]) == "a 3.txt")
        // Directories keep their dot — the suffix goes at the very end.
        #expect(Sut.availableName("My.app", isDirectory: true, existing: ["My.app"]) == "My.app 2")
        // Extensionless files.
        #expect(Sut.availableName("Makefile", isDirectory: false, existing: ["Makefile"]) == "Makefile 2")
    }

    @Test func availableNameTreatsNFCAndNFDAsTheSameName() {
        // An NFD drop into a folder holding the NFC twin collides on APFS —
        // `Set<String>` hashing folds the forms the same way.
        let name = CopyIntoFolderUseCase.availableName("\(nfd).txt", isDirectory: false,
                                                       existing: ["\(nfc).txt"])
        #expect(name == "\(nfd) 2.txt")
    }

    /// On a Mac's own disk "A.txt" is the file "a.txt": copied under that name it would be refused.
    @Test func aNameTakenInAnotherCaseIsTaken() {
        #expect(CopyIntoFolderUseCase.availableName("A.txt", isDirectory: false, existing: ["a.txt", "a 2.TXT"]) == "A 3.txt")
    }

    @Test func copiesUnderFreeNamesAndKeepsWhatFailed() {
        let fs = InMemoryFileSystem()
        fs.add("/box", isDirectory: true)
        fs.add("/box/a.txt")
        fs.add("/drop/a.txt")
        fs.add("/drop/b", isDirectory: true)
        fs.add("/drop/locked.txt")
        let copier = InMemoryCopier(fileSystem: fs)
        copier.failing = ["/drop/locked.txt"]

        let outcome = CopyIntoFolderUseCase(fileSystem: fs, copier: copier)(
            [URL(fileURLWithPath: "/drop/a.txt"), URL(fileURLWithPath: "/drop/b"),
             URL(fileURLWithPath: "/drop/locked.txt")],
            into: URL(fileURLWithPath: "/box"))

        #expect(outcome.copiedCount == 2)
        #expect(fs.exists("/box/a 2.txt"))
        #expect(fs.exists("/box/b"))
        #expect(outcome.failures.map(\.name) == ["locked.txt"])
        #expect(outcome.failures[0].failure == FileFailure.fake(.fileWriteNoPermission))
    }

    /// A folder that can't be listed isn't an empty one: nothing goes in, and every item says why.
    @Test func aFolderThatCantBeListedTakesNothingIn() {
        let fs = InMemoryFileSystem()
        fs.add("/box", isDirectory: true)
        fs.failListing(of: "/box")
        fs.add("/drop/a.txt")
        fs.add("/drop/b.txt")

        let outcome = CopyIntoFolderUseCase(fileSystem: fs, copier: InMemoryCopier(fileSystem: fs))(
            [URL(fileURLWithPath: "/drop/a.txt"), URL(fileURLWithPath: "/drop/b.txt")],
            into: URL(fileURLWithPath: "/box"))

        #expect(outcome.copiedCount == 0)
        #expect(outcome.failures.map(\.name) == ["a.txt", "b.txt"])
        #expect(outcome.failures.allSatisfy { $0.failure == FileFailure.fake(.fileReadNoPermission) })
        #expect(!fs.exists("/box/a.txt"))
    }

    /// A source that can't be read isn't taken for a file and copied: it fails with what reading it said.
    @Test func aSourceThatCantBeReadIsNotCopied() {
        struct CopiesAnything: FileCopying {
            func copyItem(at source: URL, to destination: URL) throws(FileFailure) -> Int { 0 }
            func abandonCopies() {}
        }
        let fs = InMemoryFileSystem()
        fs.add("/box", isDirectory: true)
        fs.add("/drop/a.txt")

        let outcome = CopyIntoFolderUseCase(fileSystem: fs, copier: CopiesAnything())(
            [URL(fileURLWithPath: "/drop/gone.txt"), URL(fileURLWithPath: "/drop/a.txt")],
            into: URL(fileURLWithPath: "/box"))

        #expect(outcome.copiedCount == 1)
        #expect(outcome.failures.map(\.name) == ["gone.txt"])
        #expect(outcome.failures.map(\.failure) == [FileFailure.fake(.fileNoSuchFile)])
    }

    /// What the copier passed over in the folders it copied is added up; a copy that failed adds nothing.
    @Test func whatWasPassedOverIsCounted() {
        let fs = InMemoryFileSystem()
        fs.add("/box", isDirectory: true)
        fs.add("/drop/one", isDirectory: true)
        fs.add("/drop/two", isDirectory: true)
        fs.add("/drop/three", isDirectory: true)
        let copier = InMemoryCopier(fileSystem: fs)
        copier.passedOver = 2
        copier.failing = ["/drop/three"]

        let outcome = CopyIntoFolderUseCase(fileSystem: fs, copier: copier)(
            ["/drop/one", "/drop/two", "/drop/three"].map { URL(fileURLWithPath: $0) },
            into: URL(fileURLWithPath: "/box"))

        #expect(outcome.copiedCount == 2)
        #expect(outcome.leftOut == 4)
        #expect(outcome.failures.map(\.name) == ["three"])
    }

    /// The fake copier leaves a taken name alone, as the real one does.
    @Test func theFakeCopierDoesNotWriteOverWhatIsThere() {
        let fs = InMemoryFileSystem()
        fs.add("/drop/a.txt")
        fs.add("/box/a.txt")
        let copier = InMemoryCopier(fileSystem: fs)

        #expect(throws: FileFailure.fake(.fileWriteFileExists)) {
            try copier.copyItem(at: URL(fileURLWithPath: "/drop/a.txt"), to: URL(fileURLWithPath: "/box/a.txt"))
        }
    }

    /// A folder doesn't go into itself, nor into one in it; what is in it, and a file, may be copied beside itself.
    @Test func aFolderDoesNotGoIntoItself() {
        let fs = InMemoryFileSystem()
        fs.add("/box", isDirectory: true)
        fs.add("/box/in", isDirectory: true)
        fs.add("/box/a.txt")
        let copy = CopyIntoFolderUseCase(fileSystem: fs, copier: InMemoryCopier(fileSystem: fs))
        let box = URL(fileURLWithPath: "/box")

        for place in ["/box", "/box/in"] {
            let outcome = copy([box], into: URL(fileURLWithPath: place))
            #expect(outcome.copiedCount == 0)
            #expect(outcome.failures.map(\.failure.cause) == [.goesIntoItself])
        }
        let inside = copy([box.appendingPathComponent("in"), box.appendingPathComponent("a.txt")], into: box)

        #expect(inside.copiedCount == 2 && inside.failures.isEmpty)
        #expect(fs.exists("/box/in 2") && fs.exists("/box/a 2.txt"))
        #expect(!fs.exists("/box/box"))
    }
}
