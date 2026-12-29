import SwiftUI
import Presentation

/// Toggle for the Dock icon: `.regular` (Dock icon visible, app menu bar at the
/// top of the screen) or `.accessory` (menu-bar-only). Goes through
/// ``AppSettingsViewModel``, which keeps the choice and asks the system — the
/// flip is immediate, no relaunch — and the app delegate applies the kept
/// choice at every launch, before any scene appears.
///
/// MenuBarExtra is independent of activation policy — the status item stays
/// visible in both modes. With Dock icon ON (the default), the user gets *both*
/// surfaces; with it OFF, only the menu bar — and the windows can go behind
/// another app's whenever any menu bar item is clicked, which the note under
/// the switch says.
struct DockIconToggle: View {
    @Bindable var appSettings: AppSettingsViewModel

    var body: some View {
        Toggle("Show icon in Dock", isOn: $appSettings.showsDockIcon)
    }
}
