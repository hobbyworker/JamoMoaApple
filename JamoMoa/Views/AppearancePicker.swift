import AppKit
import Presentation
import SwiftUI

/// The user's appearance preference for the app. ``system`` follows the OS-wide
/// setting; ``light`` and ``dark`` override it for JamoMoa only.
///
/// Persisted under ``AppearanceMode/userDefaultsKey`` (`appearanceMode`).
/// Unlike ``UILanguage``, switching takes effect *immediately* — no relaunch,
/// no `NSAlert` prompt.
///
/// The choice is the app's own appearance (`NSApplication.appearance`), which
/// every window inherits: the scenes', and those SwiftUI doesn't make — an
/// `NSAlert`, an open panel, a window a framework puts up. The app delegate
/// sets it at launch, before any window is drawn, and ``StatusBarLabel`` when
/// the setting changes. SwiftUI's `.preferredColorScheme(_:)` is not used: it
/// reaches only the scene it is on, and going back to `nil` leaves parts of an
/// open window drawn in the scheme it had (macOS 27).
nonisolated enum AppearanceMode: KeptChoice, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }

    var keptName: String {
        switch self {
        case .system: "system"
        case .light: "light"
        case .dark: "dark"
        }
    }

    static let userDefaultsKey = "appearanceMode"

    /// The kept choice, for where no view is yet — the app sets its appearance before the first window is drawn, and
    /// `@AppStorage` is a view's. `store` is where the scenes keep their view state; `nil` when what is kept there
    /// names no mode.
    static func kept(in store: UserDefaults) -> AppearanceMode? {
        AppearanceMode(keptName: store.string(forKey: userDefaultsKey) ?? AppearanceMode.system.keptName)
    }

    /// What to set `NSApplication.appearance` to. `nil` for ``system`` — the
    /// app follows the OS-wide setting.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light:  return NSAppearance(named: .aqua)
        case .dark:   return NSAppearance(named: .darkAqua)
        }
    }
}

/// Form row in the UI preferences pane, alongside
/// ``LanguagePicker``. Reads / writes the appearance choice via `@AppStorage`;
/// ``StatusBarLabel`` reads the same key and applies it.
struct AppearancePicker: View {
    @AppStorage(AppearanceMode.userDefaultsKey)
    private var mode: String = AppearanceMode.system.keptName

    var body: some View {
        Picker("Appearance", selection: $mode) {
            Text("Follow System").tag(AppearanceMode.system.keptName)
            Text("Light").tag(AppearanceMode.light.keptName)
            Text("Dark").tag(AppearanceMode.dark.keptName)
        }
    }
}
