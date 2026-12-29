import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// Banners that record what they were asked to post.
@MainActor
final class RecordingBanners: ResultBanners {
    var current: NotificationPermission = .notDetermined
    /// What the next request settles on — the user's answer to the system's prompt.
    var answer: NotificationPermission = .authorized
    private(set) var reads = 0
    private(set) var requests = 0
    private(set) var serviceResults: [ConversionResult] = []
    private(set) var serviceSubjects: [ServiceSubject?] = []
    private(set) var folderResults: [String] = []

    func permission() async -> NotificationPermission {
        reads += 1
        return current
    }

    func requestPermission() async {
        requests += 1
        if current == .notDetermined { current = answer }
    }

    func postServiceResult(_ result: ConversionResult, direction: ConversionDirection, subject: ServiceSubject?) async {
        serviceResults.append(result)
        serviceSubjects.append(subject)
    }

    func postWatchedFolderResult(_ result: ConversionResult, folderName: String) async {
        folderResults.append(folderName)
    }
}

/// A wait that only records — and throws at the `cutAt`-th wait, the way a cancelled sleep does.
final class WaitLog: @unchecked Sendable {
    // @unchecked: one test at a time, on the main actor.
    var seen: [Duration] = []
    var cutAt: Int?
    func wait(_ duration: Duration) throws {
        seen.append(duration)
        if seen.count == cutAt { throw CancellationError() }
    }
}

/// The decision to notify, and the permission as the settings pane shows it.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ResultNotificationsTests {
    private let result = ConversionResult(convertedCount: 1, failedCount: 0, scanFailureCount: 0, untouchedCount: 0)

    private func makeSUT(_ banners: RecordingBanners = RecordingBanners(),
                         settings: NotificationSettings = NotificationSettings(store: InMemoryPreferenceStore()),
                         sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }) -> ResultNotifications {
        ResultNotifications(settings: settings, banners: banners, sleep: sleep)
    }

    @Test func switchesDefaultOnAndAreKept() {
        let preferences = InMemoryPreferenceStore()
        let settings = NotificationSettings(store: preferences)
        let sut = makeSUT(settings: settings)
        #expect(sut.isEnabled && sut.showsServiceResults && sut.showsWatchedFolderResults)

        sut.showsWatchedFolderResults = false
        #expect(preferences.bool(.notifiesWatchedFolderResults) == false)
        #expect(preferences.bool(.notificationsEnabled) == nil)          // untouched ones stay unset
        #expect(!makeSUT(settings: settings).showsWatchedFolderResults)
    }

    @Test func theMasterAndEachKindGateTheirBanners() async {
        let banners = RecordingBanners()
        banners.current = .authorized
        let sut = makeSUT(banners)

        let subject = ServiceSubject(files: [URL(fileURLWithPath: "/tmp/a.txt")])
        await sut.reportServiceResult(result, direction: .compose, subject: subject)
        await sut.reportWatchedFolderResult(result, folderName: "box")
        #expect(banners.serviceResults.count == 1)
        #expect(banners.serviceSubjects == [subject])
        #expect(banners.folderResults == ["box"])

        sut.showsServiceResults = false
        await sut.reportServiceResult(result, direction: .compose, subject: nil)
        #expect(banners.serviceResults.count == 1)

        sut.isEnabled = false
        await sut.reportWatchedFolderResult(result, folderName: "box")
        #expect(banners.folderResults == ["box"])
    }

    /// Asking for an undecided permission reads the user's answer afresh — a real change after the first reading.
    @Test func aRequestSettlesAnUndecidedPermission() async {
        let banners = RecordingBanners()
        banners.current = .notDetermined
        banners.answer = .denied
        let sut = makeSUT(banners)
        #expect(sut.permission == nil)

        await sut.refreshPermission()
        #expect(sut.permission == .notDetermined)
        #expect(sut.permissionChanges == 0)               // the first reading isn't a change
        await sut.requestPermission()
        #expect(sut.permission == .denied)
        #expect(sut.permissionChanges == 1)
    }

    /// What the settings pane warns about — and so offers to do — follows the permission: a refusal points to System
    /// Settings, an undecided one can still be asked, and an allowed one (or one not read yet) needs nothing.
    @Test func theWarningFollowsThePermission() async {
        let banners = RecordingBanners()
        let sut = makeSUT(banners)
        #expect(sut.permissionWarning == nil)             // not read yet

        let cases: [(NotificationPermission, PermissionWarning?)] = [
            (.notDetermined, .undecided), (.denied, .turnedOff), (.authorized, nil), (.other, nil),
        ]
        for (permission, warning) in cases {
            banners.current = permission
            await sut.refreshPermission()
            #expect(sut.permissionWarning == warning, "\(permission)")
        }
    }

    /// Whether a banner goes out is the permission's to say — still undecided, it is asked for first (a service that
    /// finished before the launch-time request ran); only when allowed is the banner posted. A refusal stands: it isn't
    /// asked again, the run stays silent, and only the developer log says so.
    @Test func aBannerGoesOutOnlyWithThePermission() async {
        let banners = RecordingBanners()
        let sut = makeSUT(banners)
        var logged: [DeveloperLogLine] = []
        sut.developerLog = { logged += $0() }

        await sut.reportServiceResult(result, direction: .decompose, subject: nil)   // undecided → asked first
        #expect(banners.requests == 1)
        #expect(banners.serviceResults == [result])

        await sut.reportWatchedFolderResult(result, folderName: "box")              // allowed → no second ask
        #expect(banners.requests == 1)
        #expect(banners.folderResults == ["box"])
        #expect(logged.isEmpty)

        let refused = RecordingBanners()
        refused.answer = .denied
        let quiet = makeSUT(refused)
        quiet.developerLog = { logged += $0() }
        await quiet.reportServiceResult(result, direction: .decompose, subject: nil)  // asked, refused → nothing
        await quiet.reportWatchedFolderResult(result, folderName: "box")            // denied → not asked again
        #expect(refused.requests == 1)
        #expect(refused.serviceResults.isEmpty && refused.folderResults.isEmpty)
        #expect(logged == [.notificationWithheld(.decompose, result), .notificationWithheld(.compose, result)])
    }

    /// While the settings pane shows, the permission is read again every two seconds — until the task is cancelled
    /// (the pane went away).
    @Test func thePermissionIsWatchedWhileThePaneShows() async {
        let banners = RecordingBanners()
        banners.current = .denied
        let waits = WaitLog()
        let sut = makeSUT(banners, sleep: { try waits.wait($0) })

        waits.cutAt = 3
        await sut.watchPermission()
        #expect(waits.seen == [.seconds(2), .seconds(2), .seconds(2)])
        #expect(banners.reads == 3)                      // now, then after each whole wait
        #expect(sut.permission == .denied)

        let pane = Task { await sut.watchPermission() }
        pane.cancel()
        await pane.value
        #expect(banners.reads == 4)                      // the reading as it opens, and no more
    }

    @Test func onlyRealPermissionChangesCount() async {
        let banners = RecordingBanners()
        banners.current = .denied
        let sut = makeSUT(banners)
        #expect(sut.permission == nil)

        await sut.refreshPermission()
        #expect(sut.permission == .denied)
        #expect(sut.permissionChanges == 0)               // the first reading isn't a change

        await sut.refreshPermission()
        #expect(sut.permissionChanges == 0)

        await sut.requestPermission()
        #expect(banners.requests == 1)
        #expect(sut.permission == .denied)                 // a decided permission isn't asked again
        #expect(sut.permissionChanges == 0)

        banners.current = .authorized                      // flipped in System Settings
        await sut.refreshPermission()
        #expect(sut.permission == .authorized)
        #expect(sut.permissionChanges == 1)
    }

    /// A service run's subject is a value — the first name before any rename and how many came with it; the banner
    /// words it.
    @Test func aServiceSubjectIsTheFirstNameAndTheRest() throws {
        let decomposed = "\u{1112}\u{1161}\u{11AB}.txt"
        let one = try #require(ServiceSubject(files: [URL(fileURLWithPath: "/tmp").appendingPathComponent(decomposed)]))
        #expect(one.firstName.unicodeScalars.elementsEqual(decomposed.unicodeScalars))
        #expect(one.otherCount == 0)

        let files = ["a.txt", "b.txt", "c"].map { URL(fileURLWithPath: "/tmp/\($0)") }
        let three = try #require(ServiceSubject(files: files))
        #expect(three.firstName == "a.txt")
        #expect(three.otherCount == 2)

        let slashed = try #require(ServiceSubject(files: [URL(fileURLWithPath: "/tmp/비율 16:9.txt")]))
        #expect(slashed.firstName == "비율 16/9.txt")       // as Finder, where the service was called, shows it

        #expect(ServiceSubject(files: []) == nil)
    }
}
