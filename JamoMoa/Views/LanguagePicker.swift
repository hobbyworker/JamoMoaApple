import SwiftUI
import AppKit
import Presentation

/// Form row dropped at the top of the UI preferences pane. The choice is
/// ``AppSettingsViewModel/language`` — kept apart from the system's
/// `AppleLanguages`, which it writes too, because `AppleLanguages` alone can't
/// tell "chose Follow System" from "never opened the picker". On every change a
/// modal asks whether to relaunch.
///
/// A relaunch is required because `Bundle.preferredLocalizations` and
/// `CFBundleDisplayName` are resolved once at process launch and cached — so
/// changing the override at runtime would leave parts of the UI (the About
/// pane's app-name banner, every `String(localized:)` call site) one launch
/// behind. The simpler "relaunch and you're done" pattern matches every other
/// macOS app that ships an in-app language picker (Tower, Reeder, Things).
struct LanguagePicker: View {
    @Bindable var appSettings: AppSettingsViewModel
    /// The app's name, for the relaunch prompt.
    let appInfo: AppInfo

    var body: some View {
        // Korean source key gets localized via `Localizable.xcstrings`; each
        // language option's label is its OWN script (verbatim) so a user who
        // can't currently read the UI can still spot their language. Only
        // "Follow System" needs translation — the others self-identify.
        Picker("Language", selection: $appSettings.language) {
            Text("Follow System").tag(UILanguage.system)
            Text(verbatim: "English").tag(UILanguage.en)
            Text(verbatim: "한국어").tag(UILanguage.ko)
            Text(verbatim: "日本語").tag(UILanguage.ja)
            Text(verbatim: "Tiếng Việt").tag(UILanguage.vi)
        }
        .onChange(of: appSettings.language) { _, _ in
            // Dispatch async so SwiftUI's current render cycle finishes before
            // we put up a modal — `NSAlert.runModal()` is blocking, and calling
            // it synchronously inside `onChange` can stall the picker animation.
            DispatchQueue.main.async {
                promptRelaunch()
            }
        }
    }

    /// Asks whether to relaunch now or later.
    private func promptRelaunch() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Language Changed")
        alert.informativeText = String(
            localized: "\(appInfo.displayName) needs to relaunch to apply the change."
        )
        alert.addButton(withTitle: String(localized: "Relaunch Now"))
        alert.addButton(withTitle: String(localized: "Later"))

        if alert.runModal() == .alertFirstButtonReturn {
            appSettings.relaunch()
        }
    }
}
