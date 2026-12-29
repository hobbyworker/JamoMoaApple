import SwiftUI

/// What the hand-drawn controls are to VoiceOver and the other assistive features.
extension View {
    /// The header button of a strip that opens and closes: a button with a state. Not the system's own disclosure
    /// control in its place — that one has the state, and no press.
    func spoken(asDisclosureOf title: LocalizedStringKey, isExpanded: Bool) -> some View {
        accessibilityLabel(Text(title))
            .accessibilityValue(isExpanded ? Text("Expanded") : Text("Collapsed"))
    }

    /// Something shown or hidden by a click and put in order by a drag. The drag is a pair of actions here — each is
    /// `nil` where there is nowhere to go.
    func spokenMoves(earlier: (() -> Void)?, later: (() -> Void)?) -> some View {
        accessibilityActions {
            if let earlier {
                Button("Move Earlier", action: earlier)
            }
            if let later {
                Button("Move Later", action: later)
            }
        }
    }
}
