import Foundation

/// Opening the app at login. The system is the source of truth, not a stored setting: it is asked each time, and it
/// may refuse.
@MainActor
public struct LaunchAtLogin {
    private let system: AppSystem

    public init(system: AppSystem) {
        self.system = system
    }

    /// What the system holds now.
    public var isOn: Bool {
        system.launchesAtLogin
    }

    /// Asks the system. Throws when it refuses, with what it said — ``isOn`` then tells what it still holds.
    public func set(_ on: Bool) throws(FileFailure) {
        try system.setLaunchesAtLogin(on)
    }
}
