import Foundation
import Presentation
import UserNotifications

/// Forces banner presentation even while this app is frontmost. The system
/// default delivers the *active* app's notifications silently into the list
/// only — which made service banners "sometimes" vanish: whenever JamoMoa
/// happened to be the active app at delivery time (typically its Settings
/// window was in front mid-testing), the banner was skipped while the
/// notification still piled up in Notification Center.
final class NotificationBannerPolicy: NSObject, UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

/// The result banners — the feedback surface of the runs that have no window
/// (a Finder service, a watched folder's pass). Words and posts them through
/// Notification Center. Whether to post at all, and when to ask for the
/// permission, is ``ResultNotifications``' decision; this is the banner itself.
///
/// Authorization is requested **up front at launch**: a lazy first-service-use
/// prompt appears while the user is in *Finder*, not the app, and its unclear
/// provenance got it reflexively denied in live testing. First launch is the
/// onboarding moment where a permission ask is expected. A denied permission
/// is respected either way: the run stays silent and only the developer log
/// records the summary.
@MainActor
final class NotificationBanners: ResultBanners {
    /// The center keeps only a weak-ish reference semantics-wise — hold the
    /// delegate for the app's lifetime so the banner policy never silently
    /// disappears.
    private let bannerPolicy = NotificationBannerPolicy()

    /// Must be in place before any delivery — at launch.
    func installBannerPolicy() {
        UNUserNotificationCenter.current().delegate = bannerPolicy
    }

    func permission() async -> NotificationPermission {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        case .authorized: .authorized
        default: .other
        }
    }

    /// The system prompt shows only while the decision is undetermined — every
    /// later call resolves instantly from the stored answer.
    func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// `subject` is what was converted — worded as the notification subtitle
    /// (a file name, or "X and N more"). Besides telling the user *what*
    /// just got renamed, it keeps consecutive notifications from being
    /// byte-identical: macOS quietly stops bannering repeated identical
    /// notifications (they still pile up in Notification Center), which made
    /// back-to-back service runs look nondeterministic.
    func postServiceResult(_ result: ConversionResult, direction: ConversionDirection,
                           subject: ServiceSubject?) async {
        let content = UNMutableNotificationContent()
        content.title = switch direction {
        case .compose:   String(localized: "Compose finished")
        case .decompose: String(localized: "Decompose finished")
        }
        if let subject {
            content.subtitle = subject.text
        }
        content.body = result.summary(direction)
        await post(content)
    }

    /// Watched-folder counterpart: posted after an auto-compose pass actually
    /// converted (or failed to convert) something — no-op rescans never reach
    /// here. The folder's display name rides as the subtitle so back-to-back
    /// batches in different folders stay distinct.
    func postWatchedFolderResult(_ result: ConversionResult, folderName: String) async {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Auto-compose finished")
        content.subtitle = folderName  // runtime folder name — verbatim
        content.body = result.summary(.compose)
        await post(content)
    }

    /// Unique thread per event: usernoted coalesces notifications it considers
    /// "the same" (replacing the Notification Center entry and skipping the
    /// banner for repeats — empirically keyed on content). A distinct thread
    /// keeps each run a separate notification. Volume is low (one per explicit
    /// menu click or folder batch), so per-event groups are fine.
    private func post(_ content: UNMutableNotificationContent) async {
        content.threadIdentifier = UUID().uuidString
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// The banners of a launch that leaves the system alone — one the tests started, in the user's app's name. It asks for
/// no permission and posts nothing: the system would ask the user, and keep the answer as the app's own.
@MainActor
final class SilentBanners: ResultBanners {
    func permission() async -> NotificationPermission { .other }
    func requestPermission() async {}
    func postServiceResult(_ result: ConversionResult, direction: ConversionDirection,
                           subject: ServiceSubject?) async {}
    func postWatchedFolderResult(_ result: ConversionResult, folderName: String) async {}
}
