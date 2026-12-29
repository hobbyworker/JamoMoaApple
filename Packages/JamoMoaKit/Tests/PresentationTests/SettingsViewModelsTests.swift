import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// Settings that reach outside the screen — the Dock icon, the language,
/// opening at login, export · import · reset.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SettingsViewModelsTests {
    private struct SUT {
        let viewModel: AppSettingsViewModel
        let preferences: InMemoryPreferenceStore
        let archive: InMemorySettingsArchive
        let system: FakeAppSystem
        let files: InMemoryUserFiles
    }

    private nonisolated static let exportTime = Date(timeIntervalSince1970: 1_764_000_000)

    private func makeSUT(_ preferences: InMemoryPreferenceStore = InMemoryPreferenceStore(),
                         archive: InMemorySettingsArchive = InMemorySettingsArchive(),
                         system: FakeAppSystem = FakeAppSystem(),
                         waits: Waits = Waits(),
                         rereadLists: @escaping @MainActor () -> Void = {}) -> SUT {
        let files = InMemoryUserFiles()
        let viewModel = AppSettingsViewModel(
            interface: InterfaceSettings(store: preferences, system: system),
            launchAtLogin: LaunchAtLogin(system: system),
            transfer: SettingsTransfer(archive: archive, files: files),
            now: { Self.exportTime },
            timeZone: TimeZone(identifier: "Asia/Seoul")!,
            sleep: { try waits.wait($0) },
            rereadLists: rereadLists)
        return SUT(viewModel: viewModel, preferences: preferences, archive: archive, system: system, files: files)
    }

    /// A wait that only records — and throws at the `cutAt`-th wait, the way a sleep does when the press ends.
    final class Waits: @unchecked Sendable {
        // @unchecked: one test at a time, on the main actor.
        var seen: [Duration] = []
        var cutAt: Int?
        func wait(_ duration: Duration) throws {
            seen.append(duration)
            if seen.count == cutAt { throw CancellationError() }
        }
    }

    /// On until the user turns it off; the choice is kept and told to the system, and the next launch reads it.
    @Test func theDockIconIsKeptAndApplied() {
        let sut = makeSUT()
        #expect(sut.viewModel.showsDockIcon)

        sut.viewModel.showsDockIcon = false
        #expect(sut.preferences.bool(.showsDockIcon) == false)
        #expect(sut.system.dockIconCalls == [false])

        sut.viewModel.applyDockIcon()
        #expect(sut.system.dockIconCalls == [false, false])

        #expect(!makeSUT(sut.preferences).viewModel.showsDockIcon)
    }

    @Test func aLanguageIsKeptAndToldToTheSystemAndFollowSystemClearsIt() {
        let sut = makeSUT()
        #expect(sut.viewModel.language == .system)

        sut.viewModel.language = .ko
        #expect(sut.preferences.languageChoice() == .language("ko"))
        #expect(sut.system.preferredLanguages == [["ko"]])

        sut.viewModel.language = .system
        #expect(sut.preferences.languageChoice() == .followSystem)
        #expect(sut.system.preferredLanguages == [["ko"], nil])

        #expect(makeSUT(sut.preferences).viewModel.language == .system)
        #expect(makeSUT(InMemoryPreferenceStore(language: .language("ja"))).viewModel.language == .ja)
        // A language this build doesn't offer reads as the system's.
        #expect(makeSUT(InMemoryPreferenceStore(language: .language("fr"))).viewModel.language == .system)
    }

    @Test func aRefusedLoginItemShowsWhatTheSystemSays() {
        let system = FakeAppSystem()
        system.refusesLoginItems = true
        let sut = makeSUT(system: system)

        sut.viewModel.setLaunchesAtLogin(true)
        #expect(!sut.viewModel.launchesAtLogin)
        // The refusal is told, with what the system said.
        guard case .couldNotSetLoginItem(let reason) = sut.viewModel.problem else {
            Issue.record("the refusal wasn't told")
            return
        }
        #expect(!reason.systemText.isEmpty)
        sut.viewModel.dismissProblem()

        system.refusesLoginItems = false
        sut.viewModel.setLaunchesAtLogin(true)
        #expect(sut.viewModel.launchesAtLogin && sut.viewModel.problem == nil)
        sut.viewModel.setLaunchesAtLogin(false)
        #expect(!sut.viewModel.launchesAtLogin && sut.viewModel.problem == nil)

        system.launchesAtLogin = true
        sut.viewModel.refreshLaunchesAtLogin()
        #expect(sut.viewModel.launchesAtLogin)
    }

    @Test func importRelaunchesOnlyForASettingsFile() async throws {
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)))
        let file = URL(fileURLWithPath: "/exports/settings.plist")

        try sut.files.write(Data("junk".utf8), to: file)
        sut.viewModel.importSettings(from: file)
        for _ in 0..<20 { await Task.yield() }
        #expect(sut.system.openAttempts == 0)

        sut.viewModel.exportSettings(to: file)
        sut.viewModel.importSettings(from: file)
        await waitUntil { sut.system.quits == 1 }
        #expect(sut.system.openAttempts == 1 && sut.system.quits == 1)
        #expect(sut.archive.stored == Data("dock".utf8))
    }

    /// A relaunch quits this instance only once the new one is open — when it can't be opened, the app keeps
    /// running.
    @Test func aRelaunchThatCantOpenTheNewInstanceKeepsTheAppRunning() async {
        let system = FakeAppSystem()
        system.failsToOpenNewInstance = true
        let sut = makeSUT(system: system)

        sut.viewModel.relaunch()
        await waitUntil { system.openAttempts == 1 }
        for _ in 0..<20 { await Task.yield() }
        #expect(system.quits == 0)

        system.failsToOpenNewInstance = false
        sut.viewModel.relaunch()
        await waitUntil { system.quits == 1 }
        #expect(system.openAttempts == 2)
        #expect(system.quits == 1)
    }

    /// An export that can't be written is told, with the system's words; a successful one tells nothing. The user's
    /// dismissal clears it.
    @Test func anExportThatFailsIsTold() throws {
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)))
        let file = URL(fileURLWithPath: "/exports/settings.plist")

        sut.viewModel.exportSettings(to: file)
        #expect(sut.viewModel.problem == nil)

        sut.files.failsWriting = true
        sut.viewModel.exportSettings(to: file)
        guard case .couldNotExport(let reason) = sut.viewModel.problem else {
            Issue.record("expected couldNotExport, got \(String(describing: sut.viewModel.problem))")
            return
        }
        #expect(reason.systemText == FileFailure.fake(.fileWriteNoPermission).systemText)

        sut.viewModel.dismissProblem()
        #expect(sut.viewModel.problem == nil)
    }

    /// An import tells which way it failed — a file that can't be read (with the system's words) or one that isn't a
    /// settings file — and relaunches only for a settings file.
    @Test func anImportThatFailsIsToldAndRelaunchesNothing() async throws {
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)))
        let missing = URL(fileURLWithPath: "/exports/missing.plist")
        let junk = URL(fileURLWithPath: "/exports/junk.plist")
        try sut.files.write(Data("junk".utf8), to: junk)

        sut.viewModel.importSettings(from: missing)
        guard case .couldNotReadImport(let reason) = sut.viewModel.problem else {
            Issue.record("expected couldNotReadImport, got \(String(describing: sut.viewModel.problem))")
            return
        }
        #expect(reason.systemText == FileFailure.fake(.fileReadNoSuchFile).systemText)
        sut.viewModel.dismissProblem()

        sut.viewModel.importSettings(from: junk)
        #expect(sut.viewModel.problem == .notASettingsFile)

        for _ in 0..<20 { await Task.yield() }
        #expect(sut.system.openAttempts == 0)
        #expect(sut.archive.stored == Data("dock".utf8))
    }

    /// A relaunch whose new instance can't be opened is told, with the system's words — after a language change, an
    /// import or a reset alike — and one that opens tells nothing.
    @Test func aRelaunchThatCantOpenTheNewInstanceIsTold() async throws {
        let system = FakeAppSystem()
        system.failsToOpenNewInstance = true
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)), system: system)

        sut.viewModel.resetAllSettings()
        await waitUntil { sut.viewModel.problem != nil }
        guard case .couldNotRelaunch(let reason) = sut.viewModel.problem else {
            Issue.record("expected couldNotRelaunch, got \(String(describing: sut.viewModel.problem))")
            return
        }
        #expect(reason.systemText == FileFailure.fake(.fileReadNoSuchFile).systemText)
        #expect(system.quits == 0)
        sut.viewModel.dismissProblem()

        system.failsToOpenNewInstance = false
        sut.viewModel.relaunch()
        await waitUntil { system.quits == 1 }
        #expect(sut.viewModel.problem == nil)
    }

    /// The settings were replaced and the new instance can't be opened: this one goes on, from the settings as they are
    /// now — its lists read again, its state kept at the quit. After a language change nothing was replaced, and
    /// nothing is read again.
    @Test func replacedSettingsAreReadAgainWhenTheAppKeepsRunning() async throws {
        let system = FakeAppSystem()
        system.failsToOpenNewInstance = true
        var rereads = 0
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)), system: system,
                          rereadLists: { rereads += 1 })
        let file = URL(fileURLWithPath: "/exports/settings.plist")
        sut.viewModel.exportSettings(to: file)

        sut.viewModel.relaunch()
        await waitUntil { sut.viewModel.problem != nil }
        #expect(rereads == 0)
        sut.viewModel.dismissProblem()

        sut.viewModel.importSettings(from: file)
        await waitUntil { sut.viewModel.problem != nil }
        #expect(rereads == 1)
        sut.viewModel.dismissProblem()

        sut.viewModel.resetAllSettings()
        #expect(!sut.viewModel.keepsStateAtQuit)
        await waitUntil { sut.viewModel.problem != nil }
        #expect(rereads == 2)
        #expect(sut.viewModel.keepsStateAtQuit)
        #expect(system.quits == 0)
    }

    /// With no setting ever changed there is no file to offer, and the user is told why; with some, the export
    /// goes on to ask for a place.
    @Test func nothingToExportMeansNoFileAndIsTold() {
        let fresh = makeSUT()
        #expect(!fresh.viewModel.beginExport())
        #expect(fresh.viewModel.problem == .nothingToExport)
        fresh.viewModel.dismissProblem()
        #expect(fresh.viewModel.problem == nil)

        let changed = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)))
        #expect(changed.viewModel.beginExport())
        #expect(changed.viewModel.problem == nil)
    }

    @Test func resetEmptiesTheSettingsAndRelaunches() async {
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)))
        #expect(sut.viewModel.keepsStateAtQuit)

        sut.viewModel.resetAllSettings()

        #expect(sut.archive.removeAllCount == 1)
        #expect(sut.archive.stored == nil)
        #expect(!sut.viewModel.keepsStateAtQuit)            // the quit leaves the emptied settings alone
        await waitUntil { sut.system.quits == 1 }
        #expect(sut.system.openAttempts == 1 && sut.system.quits == 1)
    }

    /// Reset All Settings takes a press held through all five seconds — let go earlier and nothing is erased, and the
    /// next press counts five again. At zero the screen puts its confirmation away first, and the reset follows.
    @Test func aResetNeedsTheWholeHold() async {
        let waits = Waits()
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)), waits: waits)
        var order: [String] = []
        let hold = sut.viewModel.resetHold { order.append("sheet put away, relaunches \(sut.system.openAttempts)") }
        #expect(hold.seconds == 5 && hold.remaining == nil)

        waits.cutAt = 3                                       // let go during the third second
        await hold.hold()
        #expect(hold.remaining == nil)
        #expect(waits.seen == Array(repeating: .seconds(1), count: 3))
        #expect(order.isEmpty)
        #expect(sut.archive.removeAllCount == 0 && sut.system.openAttempts == 0)
        hold.release()
        #expect(hold.remaining == nil)

        waits.seen = []
        waits.cutAt = nil
        await hold.hold()                                     // a new press counts all five again
        #expect(waits.seen == Array(repeating: .seconds(1), count: 5))
        #expect(hold.remaining == 0)
        #expect(order == ["sheet put away, relaunches 0"])    // the sheet goes first, the reset after
        #expect(sut.archive.removeAllCount == 1 && sut.archive.stored == nil)
        #expect(!sut.viewModel.keepsStateAtQuit)            // the quit leaves the emptied settings alone
        await waitUntil { sut.system.quits == 1 }
        #expect(sut.system.openAttempts == 1)
    }

    /// A press let go during a wait counts no further once the wait is over, and a press begun meanwhile counts
    /// alone: the reset happens once.
    @Test func aPressThatEndedDuringAWaitCountsNoFurther() async {
        final class Presses: @unchecked Sendable {
            // @unchecked: touched on the main actor only.
            var hold: ResetHold?
            var second: Task<Void, Never>?
            var waits = 0
            var confirms = 0
        }
        let presses = Presses()
        let hold = ResetHold(sleep: { _ in
            await MainActor.run {
                presses.waits += 1
                guard presses.waits == 1 else { return }
                presses.hold?.release()                       // let go during the first second,
                #expect(presses.hold?.remaining == nil)
                presses.second = Task { await presses.hold?.hold() }   // and pressed again
            }
        }, confirm: { presses.confirms += 1 })
        presses.hold = hold

        await hold.hold()
        await presses.second?.value

        #expect(presses.confirms == 1)
        #expect(presses.waits == 6)                           // the first press's one, and the second's five
        #expect(hold.remaining == 0)
    }

    /// Asked again while the new instance is still being opened, a relaunch opens no second one.
    @Test func aRelaunchUnderWayIsNotStartedAgain() async {
        let sut = makeSUT()
        sut.viewModel.relaunch()
        sut.viewModel.relaunch()
        await waitUntil { sut.system.quits == 1 }
        for _ in 0..<20 { await Task.yield() }
        #expect(sut.system.openAttempts == 1 && sut.system.quits == 1)
    }

    /// A press that ended (its task cancelled) stops there, even when the wait itself wasn't cut.
    @Test func aCancelledHoldResetsNothing() async {
        let sut = makeSUT(archive: InMemorySettingsArchive(Data("dock".utf8)))
        let hold = sut.viewModel.resetHold {}
        let press = Task { await hold.hold() }
        press.cancel()
        await press.value
        #expect(hold.remaining == nil)
        for _ in 0..<20 { await Task.yield() }
        #expect(sut.archive.removeAllCount == 0 && sut.system.openAttempts == 0)
    }

    /// The suggested name is the app's file stem and the moment of the export in the user's time zone — the form the
    /// screen named it in before (`yyyyMMdd-HHmmss`), the settings' own extension.
    @Test func anExportIsNamedForTheMomentInTheUsersTimeZone() {
        // The export moment is 16:00:00 UTC — 01:00:00 the next day in Seoul.
        #expect(makeSUT().viewModel.suggestedExportName(fileStem: "JamoMoa") == "JamoMoa-settings-20251125-010000.settings")
    }

    @Test func summonShortcutsAreReadSetAndPressedThroughTheDomain() {
        let shortcuts = FakeGlobalShortcuts()
        let viewModel = SummonShortcutsViewModel(shortcuts: SummonShortcuts(shortcuts: shortcuts))
        #expect(viewModel.chord(for: .manualConvert) == nil)

        viewModel.setChord(ShortcutChord(keyCode: 0, modifiers: 256), for: .watchedFolders)
        #expect(shortcuts.chord(for: .watchedFolders) == KeyChord(keyCode: 0, modifiers: 256))
        #expect(viewModel.chord(for: .watchedFolders) == ShortcutChord(keyCode: 0, modifiers: 256))
        viewModel.setChord(nil, for: .watchedFolders)
        #expect(shortcuts.chord(for: .watchedFolders) == nil)

        var pressed: [FeatureWindow] = []
        viewModel.onPress { pressed.append($0) }
        shortcuts.press(.watchedFolders)
        shortcuts.press(.manualConvert)
        #expect(pressed == [.watchedFolders, .manualConvert])
    }

    @Test func windowRequestsAreHandedOverOnce() {
        let requests = WindowRequests()
        requests.open(.watchedFolders)
        requests.open(.manualConvert)
        #expect(requests.take() == [.watchedFolders, .manualConvert])
        #expect(requests.take().isEmpty)
    }
}
