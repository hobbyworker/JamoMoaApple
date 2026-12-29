import Observation

/// Reset All Settings is confirmed by holding: only a press that lasts until the count reaches zero resets anything, so
/// a slip of the mouse can't reach something that can't be undone. The count and what zero does are decided here, with
/// the wait handed in; the screen says when the press starts and ends, and draws the count.
@MainActor
@Observable
public final class ResetHold {
    /// How long the press has to last, in seconds.
    public let seconds = 5
    /// Seconds left while the press lasts — 0 once it lasted; `nil` while there is no press.
    public private(set) var remaining: Int?

    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private let confirm: @MainActor () -> Void
    /// Which press the count belongs to: one that ended, or was followed by another, counts no further.
    @ObservationIgnored private var press = 0

    init(sleep: @escaping @Sendable (Duration) async throws -> Void, confirm: @escaping @MainActor () -> Void) {
        self.sleep = sleep
        self.confirm = confirm
    }

    /// The press started: counts down a second at a time and confirms at zero. Ends early, confirming nothing, when the
    /// task it runs in is cancelled — the press ended, or the sheet went away. A new press starts over at ``seconds``.
    public func hold() async {
        press += 1
        let mine = press
        remaining = seconds
        while let left = remaining {
            // At zero the count stays on 0 while what confirming does takes over.
            guard left > 0 else {
                confirm()
                return
            }
            let lasted = (try? await sleep(.seconds(1))) != nil && !Task.isCancelled
            // The press may have ended during the wait, or another begun: the count is no longer this one's.
            guard press == mine else { return }
            guard lasted else {
                remaining = nil
                return
            }
            remaining = left - 1
        }
    }

    /// The press ended before zero.
    public func release() {
        press += 1
        remaining = nil
    }
}
