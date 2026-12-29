import Domain
import Fakes
import Testing

/// What the app does with files comes to an end before it quits — every kind of it.
struct EndFileWorkUseCaseTests {
    @Test func renamesCopiesAndArchivesAllEnd() {
        let fs = InMemoryFileSystem()
        let copier = InMemoryCopier(fileSystem: fs)
        let archive = RecordingArchive()

        EndFileWorkUseCase(fileSystem: fs, copier: copier, archive: archive)()

        #expect(fs.hasEndedRenames && copier.hasAbandoned && archive.hasAbandoned)
    }
}
