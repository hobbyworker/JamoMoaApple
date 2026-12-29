import Foundation

/// What the app asks of the system about itself.
@MainActor
public protocol AppSystem: AnyObject {
    /// Whether the app opens at login.
    var launchesAtLogin: Bool { get }
    /// Turns opening at login on or off. Throws when the system refuses (a sandboxed app may need the user's approval)
    /// — ``launchesAtLogin`` then tells what it still holds.
    func setLaunchesAtLogin(_ on: Bool) throws(FileFailure)
    /// Shows the app in the Dock and the app switcher, with its menu bar — or keeps it to its status item.
    func showDockIcon(_ shows: Bool)
    /// The languages the app runs in from its next launch on — `nil` for the system's own order.
    func setPreferredLanguages(_ codes: [String]?)
    /// Opens a fresh instance of the app — for changes that only take hold at launch — and hands it the front: it
    /// comes forward with its windows, as this one was when the user asked. Throws when the system couldn't open it;
    /// this instance runs on either way.
    func openNewInstance() async throws(FileFailure)
    /// Quits this instance.
    func quit()
}
