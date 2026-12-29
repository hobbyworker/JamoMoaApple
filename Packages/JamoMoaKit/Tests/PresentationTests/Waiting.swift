import Foundation

/// Waits for work the view model started off the main actor to land — polling a condition rather than guessing a
/// duration, with a generous deadline so a slow machine fails loudly instead of flaking.
@MainActor
func waitUntil(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(10)) async {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while !condition(), clock.now < deadline {
        try? await Task.sleep(for: .milliseconds(1))
    }
}
