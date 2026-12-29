import Domain
import Foundation
import Observation

/// What the system lets the app's notifications do.
public enum NotificationPermission: Sendable, Equatable {
    case notDetermined
    case denied
    case authorized
    /// Provisional, ephemeral, or a kind this build doesn't know — nothing to warn about.
    case other
}

/// What Settings ▸ Notifications warns about the system's permission, and so what it offers to do about it.
public enum PermissionWarning: Sendable, Equatable {
    /// The user turned the app's notifications off in System Settings: no banner will appear whatever the switches
    /// say — the way back is System Settings.
    case turnedOff
    /// Nobody has decided yet — the app can still ask.
    case undecided
}

/// What a Finder-service run was handed, as its banner names it: the first item's name and how many came with it.
/// The names are taken before the run renames anything.
public nonisolated struct ServiceSubject: Sendable, Equatable {
    /// The first item's name, as Finder shows it.
    public let firstName: String
    /// How many items came besides the first.
    public let otherCount: Int

    /// `nil` when the run was handed nothing.
    public init?(files: [URL]) {
        guard let first = files.first else { return nil }
        firstName = ShownName.of(first.lastPathComponent)
        otherCount = files.count - 1
    }
}

/// The banners that report a run without a window. Words and posts them; implemented on the screen side, where the
/// words are. Whether — and when — to ask for the permission or to post is ``ResultNotifications``' decision.
@MainActor
public protocol ResultBanners: AnyObject {
    func permission() async -> NotificationPermission
    /// The system's one-time prompt; nothing happens once the user has decided.
    func requestPermission() async
    /// A Finder-service run. `subject` is what it was handed — the banner words it.
    func postServiceResult(_ result: ConversionResult, direction: ConversionDirection, subject: ServiceSubject?) async
    /// A watched folder's auto-compose pass that converted or failed something.
    func postWatchedFolderResult(_ result: ConversionResult, folderName: String) async
}

/// Settings ▸ Notifications and the decision to notify: a master switch for the app's notifications as a whole
/// (independent of the system's permission — off means nothing is ever handed to the system), one switch per kind
/// under it, and the system's permission as last read.
@MainActor
@Observable
public final class ResultNotifications {
    /// The master switch. Default on.
    public var isEnabled: Bool {
        didSet { settings.isEnabled = isEnabled }
    }
    /// The Finder-service result banner. Only consulted while the master is on. Default on.
    public var showsServiceResults: Bool {
        didSet { settings.showsServiceResults = showsServiceResults }
    }
    /// The watched-folder auto-compose banner. Only consulted while the master is on. Default on.
    public var showsWatchedFolderResults: Bool {
        didSet { settings.showsWatchedFolderResults = showsWatchedFolderResults }
    }

    /// The system's permission — `nil` until first read.
    public private(set) var permission: NotificationPermission?
    /// Counts the permission's real changes — not its first reading — so a screen can animate exactly those.
    public private(set) var permissionChanges = 0

    /// What the settings pane warns about the permission — `nil` while it is allowed, of a kind with nothing to warn
    /// about, or not read yet.
    public var permissionWarning: PermissionWarning? {
        switch permission {
        case .denied: .turnedOff
        case .notDetermined: .undecided
        case .authorized, .other, nil: nil
        }
    }

    /// Where the developer log's lines go — set by the composition root.
    @ObservationIgnored public var developerLog: DeveloperLogWriter?

    @ObservationIgnored private let settings: NotificationSettings
    @ObservationIgnored private let banners: ResultBanners
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    /// - Parameter sleep: the wait between readings of the permission while the settings pane shows it — handed in,
    ///   like the clock.
    public init(settings: NotificationSettings, banners: ResultBanners,
                sleep: @escaping @Sendable (Duration) async throws -> Void) {
        self.settings = settings
        self.banners = banners
        self.sleep = sleep
        isEnabled = settings.isEnabled
        showsServiceResults = settings.showsServiceResults
        showsWatchedFolderResults = settings.showsWatchedFolderResults
    }

    /// Reads the permission now, then every two seconds until the task it runs in is cancelled. The system posts no
    /// event when the user flips it in System Settings, so the pane runs this for as long as it is showing — the
    /// warning row reacts side by side without the app being activated again. One settings query every two seconds
    /// costs nothing measurable.
    public func watchPermission() async {
        await refreshPermission()
        while !Task.isCancelled {
            do {
                try await sleep(.seconds(2))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await refreshPermission()
        }
    }

    /// Reads the permission again.
    public func refreshPermission() async {
        let current = await banners.permission()
        if permission == nil {
            permission = current
        } else if permission != current {
            permission = current
            permissionChanges += 1
        }
    }

    /// The system's one-time prompt (a no-op once decided), then a fresh reading.
    public func requestPermission() async {
        await banners.requestPermission()
        await refreshPermission()
    }

    /// Reports a Finder-service run — unless the user turned that off, or the system doesn't let banners through.
    public func reportServiceResult(_ result: ConversionResult, direction: ConversionDirection,
                                    subject: ServiceSubject?) async {
        guard isEnabled, showsServiceResults else { return }
        guard await mayPost() else {
            developerLog? { [.notificationWithheld(direction, result)] }
            return
        }
        await banners.postServiceResult(result, direction: direction, subject: subject)
    }

    /// Reports a watched folder's pass — unless the user turned that off, or the system doesn't let banners through.
    public func reportWatchedFolderResult(_ result: ConversionResult, folderName: String) async {
        guard isEnabled, showsWatchedFolderResults else { return }
        guard await mayPost() else {
            developerLog? { [.notificationWithheld(.compose, result)] }
            return
        }
        await banners.postWatchedFolderResult(result, folderName: folderName)
    }

    /// Whether the system lets a banner through — only once it is allowed. The permission is asked for at launch;
    /// while it is still undecided here (a cold-launched service finishing before that request ran), it is asked for
    /// first. A denied permission is respected: the run stays silent.
    private func mayPost() async -> Bool {
        if await banners.permission() == .notDetermined {
            await banners.requestPermission()
        }
        return await banners.permission() == .authorized
    }
}
