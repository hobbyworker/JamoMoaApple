import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// The manual-convert flow's view model: options kept through the settings,
/// copies and reveals through their use cases, and requests to open files
/// that wait for the list to be free.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ContentViewModelTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    private struct SUT {
        let viewModel: ContentViewModel
        let preferences: InMemoryPreferenceStore
        let clipboard: RecordingClipboard
        let finder: RecordingFinder
        let access: FakeScopedAccess
    }

    private func makeSUT(_ fs: InMemoryFileSystem,
                         preferences: InMemoryPreferenceStore = InMemoryPreferenceStore()) -> SUT {
        let clipboard = RecordingClipboard()
        let finder = RecordingFinder()
        let access = FakeScopedAccess()
        let viewModel = ContentViewModel(
            buildPlan: BuildNormalizationPlanUseCase(fileSystem: fs, newID: SequentialIDs().source),
            holdAccess: HoldAccessUseCase(access: access),
            normalizePlan: NormalizePlanUseCase(fileSystem: fs),
            options: ConversionOptions(store: preferences),
            copyNames: CopyNamesUseCase(clipboard: clipboard),
            revealFiles: RevealFilesUseCase(revealer: finder)
        )
        return SUT(viewModel: viewModel, preferences: preferences, clipboard: clipboard, finder: finder,
                   access: access)
    }

    private func rows(_ viewModel: ContentViewModel) -> [ItemRow] {
        if case .review(let list) = viewModel.phase { return list.items }
        return []
    }

    @Test func optionsStartFromTheSettingsAndAreKeptThere() {
        let preferences = InMemoryPreferenceStore([.copiesExtension: false])
        let sut = makeSUT(InMemoryFileSystem(), preferences: preferences)

        #expect(sut.viewModel.addsFolderContentsRecursively)
        #expect(sut.viewModel.copiesComposedName)
        #expect(!sut.viewModel.copiesExtension)

        sut.viewModel.copiesComposedName = false
        #expect(preferences.bool(.copiesComposedName) == false)
        #expect(preferences.bool(.addsFolderContentsRecursively) == nil)   // untouched ones stay unset
    }

    @Test func copyingShapesEachNameAndWritesOnce() async {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        fs.add("/d/\(nfd).txt")
        fs.add("/d/My.app", isDirectory: true)
        let sut = makeSUT(fs)
        sut.viewModel.addsFolderContentsRecursively = false
        sut.viewModel.load([URL(fileURLWithPath: "/d/\(nfd).txt"), URL(fileURLWithPath: "/d/My.app")])
        await waitUntil { !sut.viewModel.isBusy }

        sut.viewModel.copiesExtension = false
        sut.viewModel.copyNames(rows(sut.viewModel))

        #expect(sut.clipboard.copies.count == 1)
        #expect(Array(sut.clipboard.copies[0].unicodeScalars) == Array("\(nfc)\nMy.app".unicodeScalars))

        sut.viewModel.copyNames([])
        #expect(sut.clipboard.copies.count == 1)            // nothing selected, nothing written
    }

    /// The window's Compress button: the selected rows, or the whole list when none of its rows is selected. A row
    /// inside a folder that is taken isn't taken again.
    @Test func compressingTakesTheSelectionOrTheWholeList() async throws {
        let fs = InMemoryFileSystem()
        fs.add("/d", isDirectory: true)
        fs.add("/d/a.txt")
        fs.add("/e.txt")
        let sut = makeSUT(fs)
        let handedOver = [URL(fileURLWithPath: "/d"), URL(fileURLWithPath: "/e.txt")]
        sut.viewModel.load(handedOver)
        await waitUntil { !sut.viewModel.isBusy }
        let listed = rows(sut.viewModel)
        #expect(Set(listed.map(\.url.path)) == ["/d", "/d/a.txt", "/e.txt"])
        let inner = try #require(listed.first { $0.url.path == "/d/a.txt" })

        let whole = try #require(sut.viewModel.compressionSource(forSelection: []))
        #expect(Set(whole.files.map(\.path)) == ["/d", "/e.txt"])
        #expect(whole.handedOver == handedOver)

        let one = try #require(sut.viewModel.compressionSource(forSelection: [inner.id]))
        #expect(one.files.map(\.path) == ["/d/a.txt"])

        // A row that has left the list is no selection.
        let stale = try #require(sut.viewModel.compressionSource(forSelection: [UUID()]))
        #expect(Set(stale.files.map(\.path)) == ["/d", "/e.txt"])

        #expect(sut.viewModel.compressionSource(of: []) == nil)
        #expect(sut.viewModel.compressionSource(of: [UUID()]) == nil)
    }

    /// The strip about names their volume decides the form of: shown while the list holds such names and the user
    /// hasn't dismissed it. Dismissed, it stays away while the list goes on holding such names, and is back once a
    /// list that had none gets some again.
    @Test func aDismissedVolumeStripStaysAwayWhileTheListHoldsSuchNames() async throws {
        let fs = InMemoryFileSystem()
        fs.add("/fat", isDirectory: true)
        fs.keepNamesInOwnForm(under: "/fat", declared: .composed)
        fs.add("/fat/\(nfd).txt")
        fs.add("/fat/\(nfd)2.txt")
        fs.add("/plain.txt")
        let sut = makeSUT(fs)
        #expect(sut.viewModel.keptFormNotices.isEmpty)

        sut.viewModel.load([URL(fileURLWithPath: "/fat/\(nfd).txt"), URL(fileURLWithPath: "/plain.txt")])
        await waitUntil { !sut.viewModel.isBusy }
        #expect(sut.viewModel.keptFormNotices == [.storedComposed])

        sut.viewModel.dismissKeptFormNotice(.storedComposed)
        #expect(sut.viewModel.keptFormNotices.isEmpty)

        sut.viewModel.load([URL(fileURLWithPath: "/fat/\(nfd)2.txt")])
        await waitUntil { !sut.viewModel.isBusy }
        #expect(sut.viewModel.keptFormNotices.isEmpty)

        let onTheVolume = rows(sut.viewModel).filter { $0.keptForm != nil }.map(\.id)
        #expect(onTheVolume.count == 2)
        sut.viewModel.removeItems(Set(onTheVolume))
        #expect(rows(sut.viewModel).map(\.url.path) == ["/plain.txt"])
        sut.viewModel.load([URL(fileURLWithPath: "/fat/\(nfd).txt")])
        await waitUntil { !sut.viewModel.isBusy }
        #expect(sut.viewModel.keptFormNotices == [.storedComposed])
    }

    @Test func anEmptyListHasNothingToCompress() {
        let sut = makeSUT(InMemoryFileSystem())
        #expect(sut.viewModel.compressionSource(forSelection: []) == nil)
        #expect(sut.viewModel.compressionSource(of: [UUID()]) == nil)
    }

    @Test func whatIsInTheListStaysReachableUntilTheListIsEmpty() async {
        let fs = InMemoryFileSystem()
        fs.add("/a", isDirectory: true)
        fs.add("/b", isDirectory: true)
        fs.add("/a/\(nfd).txt")
        fs.add("/b/\(nfd).txt")
        let sut = makeSUT(fs)

        sut.viewModel.load([URL(fileURLWithPath: "/a")])
        await waitUntil { !sut.viewModel.isBusy }
        sut.viewModel.load([URL(fileURLWithPath: "/b")])
        await waitUntil { !sut.viewModel.isBusy }
        #expect(sut.access.heldPaths == ["/a", "/b"])

        sut.viewModel.composeAll()
        await waitUntil { !sut.viewModel.isBusy }
        #expect(sut.access.heldPaths == ["/a", "/b"])       // a row can be converted again

        let listed = rows(sut.viewModel)
        sut.viewModel.removeItems([listed[0].id])
        #expect(sut.access.heldPaths == ["/a", "/b"])
        sut.viewModel.removeItems(Set(listed.map(\.id)))
        #expect(sut.access.heldPaths.isEmpty)

        sut.viewModel.load([URL(fileURLWithPath: "/a")])
        await waitUntil { !sut.viewModel.isBusy }
        #expect(sut.access.heldPaths == ["/a"])
        sut.viewModel.removeAll()
        #expect(sut.access.heldPaths.isEmpty)
    }

    @Test func revealingShowsEveryRow() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/a.txt")
        fs.add("/d/b.txt")
        let sut = makeSUT(fs)
        sut.viewModel.load([URL(fileURLWithPath: "/d/a.txt"), URL(fileURLWithPath: "/d/b.txt")])
        await waitUntil { !sut.viewModel.isBusy }

        sut.viewModel.revealInFinder(rows(sut.viewModel))
        sut.viewModel.revealInFinder([])

        #expect(sut.finder.reveals.map { $0.map(\.path) } == [["/d/a.txt", "/d/b.txt"]])
    }

    /// Remove All does nothing while files are being read: what is read would bring a list back.
    @Test func removingAllWaitsWhileTheListIsBusy() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/a.txt")
        let sut = makeSUT(fs)

        sut.viewModel.load([URL(fileURLWithPath: "/d/a.txt")])
        #expect(sut.viewModel.isBusy)
        sut.viewModel.removeAll()
        #expect(sut.viewModel.isBusy)                           // still reading, not back at the drop zone
        await waitUntil { !sut.viewModel.isBusy }
        #expect(rows(sut.viewModel).map(\.url.path) == ["/d/a.txt"])

        sut.viewModel.removeAll()
        #expect(sut.viewModel.phase == .idle)
    }

    /// What is dropped and gone before it is read arrives as a reference that leads nowhere — a URL with no path.
    /// Each is told, with no path to name, and two are two.
    @Test func whatWasGoneBeforeItWasReadIsToldWithoutAPath() async throws {
        let sut = makeSUT(InMemoryFileSystem())
        let gone = try #require(URL(string: "com-apple-unresolvable-file-reference-url:"))
        #expect(gone.path.isEmpty)

        sut.viewModel.load([gone, gone, URL(fileURLWithPath: "/gone.txt")])
        await waitUntil { !sut.viewModel.isBusy }

        guard case .review(let list) = sut.viewModel.phase else {
            Issue.record("no list")
            return
        }
        #expect(list.scanFailures.map(\.path) == [nil, nil, "/gone.txt"])
        #expect(Set(list.scanFailures.map(\.id)).count == 3)
    }

    /// A list that holds nothing but what couldn't be read goes back to the drop zone once that is dismissed; one
    /// that holds names keeps them.
    @Test func dismissingWhatCouldNotBeReadLeavesNoEmptyList() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/a.txt")
        let sut = makeSUT(fs)
        func failures() -> Int {
            if case .review(let list) = sut.viewModel.phase { return list.scanFailures.count }
            return 0
        }

        sut.viewModel.load([URL(fileURLWithPath: "/gone.txt")])
        await waitUntil { !sut.viewModel.isBusy }
        #expect(failures() == 1 && rows(sut.viewModel).isEmpty)
        sut.viewModel.dismissScanFailures()
        #expect(sut.viewModel.phase == .idle)

        sut.viewModel.load([URL(fileURLWithPath: "/gone.txt"), URL(fileURLWithPath: "/d/a.txt")])
        await waitUntil { !sut.viewModel.isBusy }
        #expect(failures() == 1)
        sut.viewModel.dismissScanFailures()
        #expect(failures() == 0)
        #expect(rows(sut.viewModel).map(\.url.path) == ["/d/a.txt"])
    }

    @Test func anOpenRequestWaitsWhileTheListIsBusy() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/a.txt")
        fs.add("/d/b.txt")
        let sut = makeSUT(fs)

        sut.viewModel.load([URL(fileURLWithPath: "/d/a.txt")])
        sut.viewModel.requestOpen([URL(fileURLWithPath: "/d/b.txt")])
        #expect(sut.viewModel.isBusy)
        #expect(!sut.viewModel.startPendingOpen())             // busy: it waits
        #expect(sut.viewModel.pendingOpenURLs.count == 1)

        await waitUntil { !sut.viewModel.isBusy }
        #expect(sut.viewModel.startPendingOpen())
        #expect(sut.viewModel.pendingOpenURLs.isEmpty)
        await waitUntil { !sut.viewModel.isBusy }
        #expect(rows(sut.viewModel).map(\.url.path) == ["/d/a.txt", "/d/b.txt"])
        #expect(!sut.viewModel.startPendingOpen())             // nothing left
    }

    @Test func composingASelectionConvertsOnlyWhatItCan() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/\(nfd)-1.txt")
        fs.add("/d/\(nfd)-2.txt")
        fs.add("/d/plain.txt")
        let sut = makeSUT(fs)
        sut.viewModel.load(["\(nfd)-1.txt", "\(nfd)-2.txt", "plain.txt"].map { URL(fileURLWithPath: "/d/\($0)") })
        await waitUntil { !sut.viewModel.isBusy }
        let listed = rows(sut.viewModel)

        // Nothing eligible: no run at all.
        sut.viewModel.composeItems([listed[2].id])
        #expect(sut.viewModel.conversionsCompleted == 0)

        sut.viewModel.composeItems([listed[0].id, listed[2].id])
        await waitUntil { sut.viewModel.conversionsCompleted == 1 }

        #expect(fs.exists("/d/\(nfc)-1.txt"))
        #expect(fs.exists("/d/\(nfd)-2.txt"))
        #expect(rows(sut.viewModel).map(\.state) == [.composed, .decomposed, .neutral])
    }

    /// The count of finished conversions — the app's event a feature from outside the repository may watch — counts a
    /// run that converted something: one where every rename failed isn't counted.
    @Test func onlyARunThatConvertedSomethingIsCounted() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/\(nfd)-1.txt")
        fs.add("/d/\(nfd)-2.txt")
        fs.failRename(of: "/d/\(nfd)-1.txt")
        let sut = makeSUT(fs)
        sut.viewModel.load(["\(nfd)-1.txt", "\(nfd)-2.txt"].map { URL(fileURLWithPath: "/d/\($0)") })
        await waitUntil { !sut.viewModel.isBusy }
        let listed = rows(sut.viewModel)

        sut.viewModel.composeItems([listed[0].id])            // every rename in the run fails
        await waitUntil { !sut.viewModel.isApplying }
        #expect(rows(sut.viewModel)[0].failure != nil)
        #expect(sut.viewModel.conversionsCompleted == 0)

        sut.viewModel.composeAll()                             // one fails again, one converts
        await waitUntil { !sut.viewModel.isApplying }
        #expect(rows(sut.viewModel).map(\.state) == [.decomposed, .composed])
        #expect(sut.viewModel.conversionsCompleted == 1)
    }

    /// What the window's buttons and drop can do comes from the view model — the same values its own guards go by.
    @Test func whatTheButtonsAndTheDropCanDoComesFromTheViewModel() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/\(nfd).txt")
        fs.add("/d/plain.txt")
        let sut = makeSUT(fs)
        #expect(!sut.viewModel.canComposeAll && !sut.viewModel.offersDecomposeAll)

        #expect(sut.viewModel.load([URL(fileURLWithPath: "/d/\(nfd).txt"), URL(fileURLWithPath: "/d/plain.txt")]))
        #expect(!sut.viewModel.load([URL(fileURLWithPath: "/d/plain.txt")]))     // busy: the drop springs back
        await waitUntil { !sut.viewModel.isBusy }
        let listed = rows(sut.viewModel)
        #expect(sut.viewModel.canComposeAll)
        #expect(!sut.viewModel.offersDecomposeAll && !sut.viewModel.canDecomposeAll)
        #expect(sut.viewModel.canCompose([listed[0].id, listed[1].id]))
        #expect(!sut.viewModel.canCompose([listed[1].id]))                       // nothing there to compose

        sut.viewModel.composeAll()
        #expect(!sut.viewModel.canComposeAll && !sut.viewModel.canCompose([listed[0].id]))   // a run in flight
        await waitUntil { !sut.viewModel.isApplying }
        #expect(!sut.viewModel.canComposeAll)
        #expect(sut.viewModel.offersDecomposeAll && sut.viewModel.canDecomposeAll)
    }

    /// Decomposing takes composed names back apart on disk — all of them, or only the rows chosen — and leaves the
    /// names with nothing to take apart alone.
    @Test func decomposingTakesComposedNamesApart() async {
        let fs = InMemoryFileSystem()
        for name in ["\(nfc) 1.txt", "\(nfc) 2.txt", "\(nfc) 3.txt", "plain.txt"] { fs.add("/d/\(name)") }
        let sut = makeSUT(fs)
        sut.viewModel.load(["\(nfc) 1.txt", "\(nfc) 2.txt", "\(nfc) 3.txt", "plain.txt"].map {
            URL(fileURLWithPath: "/d/\($0)")
        })
        await waitUntil { !sut.viewModel.isBusy }
        let listed = rows(sut.viewModel)
        #expect(listed.map(\.state) == [.composed, .composed, .composed, .neutral])

        sut.viewModel.decomposeItems([listed[1].id, listed[3].id])     // the plain name is passed over
        await waitUntil { !sut.viewModel.isApplying }
        #expect(rows(sut.viewModel).map(\.state) == [.composed, .decomposed, .composed, .neutral])
        #expect(fs.exists("/d/\(nfd) 2.txt") && fs.exists("/d/\(nfc) 1.txt") && fs.exists("/d/\(nfc) 3.txt"))

        sut.viewModel.decomposeAll()
        #expect(!sut.viewModel.canDecomposeAll)                          // a run in flight
        await waitUntil { !sut.viewModel.isApplying }
        #expect(rows(sut.viewModel).map(\.state) == [.decomposed, .decomposed, .decomposed, .neutral])
        #expect(fs.exists("/d/\(nfd) 1.txt") && fs.exists("/d/\(nfd) 3.txt") && fs.exists("/d/plain.txt"))
        #expect(!sut.viewModel.offersDecomposeAll && sut.viewModel.canComposeAll)
    }

    @Test func droppingTheSameThingsAgainDoesNotListThemTwice() async {
        let fs = InMemoryFileSystem()
        fs.add("/d/\(nfd).txt")
        let sut = makeSUT(fs)
        let url = URL(fileURLWithPath: "/d/\(nfd).txt")

        sut.viewModel.load([url])
        await waitUntil { !sut.viewModel.isBusy }
        sut.viewModel.load([url])
        await waitUntil { !sut.viewModel.isBusy }

        #expect(rows(sut.viewModel).count == 1)
    }
}
