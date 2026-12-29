import AppKit
import Presentation

/// Receives the four NSServices declared in both Info.plists (Finder
/// right-click ▸ Services). Selector names must match the `NSMessage` values
/// there exactly — a mismatch is **not** a build error, it just logs "could
/// not find service provider" to Console at invocation time.
///
/// Made by the composition root and registered as `NSApp.servicesProvider` in
/// `AppDelegate.applicationWillFinishLaunching` — before `didFinish`, because
/// a service invoked while the app is *not running* cold-launches it and
/// delivers the message right after launch.
///
/// Sandbox: the pasteboard's file URLs carry the same implicit sandbox
/// extension class as drag-and-drop (`files.user-selected.read-write`), so
/// `rename(2)` works on them without explicit security-scope calls — same as
/// the drop path.
final class ServiceProvider: NSObject {
    private let conversion: FileConversion
    private let contentViewModel: ContentViewModel
    private let compression: FileCompression
    private let notifications: ResultNotifications
    private let developerLog: DeveloperLog

    init(conversion: FileConversion, contentViewModel: ContentViewModel, compression: FileCompression,
         notifications: ResultNotifications, developerLog: DeveloperLog) {
        self.conversion = conversion
        self.contentViewModel = contentViewModel
        self.compression = compression
        self.notifications = notifications
        self.developerLog = developerLog
    }

    /// "Compose with JamoMoa" — immediate, no review. Renames NFD → NFC and
    /// reports via Notification Center.
    @objc func composeFilesService(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        runImmediate(fileURLs(from: pasteboard), direction: .compose, error: error)
    }

    /// "Decompose with JamoMoa" — immediate inverse (NFC → NFD).
    @objc func decomposeFilesService(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        runImmediate(fileURLs(from: pasteboard), direction: .decompose, error: error)
    }

    /// "Open in JamoMoa" — the review flow: hand the URLs to the list, which
    /// loads them as soon as it is free (``ContentViewModel/requestOpen(_:)``)
    /// — so the user's quick options apply, exactly like a drop.
    @objc func openFilesService(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let urls = fileURLs(from: pasteboard) else {
            error.pointee = Self.noFilesError
            return
        }
        contentViewModel.requestOpen(urls)
    }

    /// "Compress with JamoMoa" — an archive whose names read right on other systems. The window asks where it goes
    /// (``ArchiveDestinationPrompt``) and shows how it is doing; the files themselves aren't renamed.
    @objc func compressFilesService(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let urls = fileURLs(from: pasteboard) else {
            error.pointee = Self.noFilesError
            return
        }
        compression.request(urls)
    }

    // MARK: - Private

    private static var noFilesError: NSString {
        String(localized: "No files were provided.") as NSString
    }

    /// The pasteboard is only valid for the duration of the service call —
    /// the caller has read it synchronously; this returns at once, and the
    /// actual work runs detached so the requester (Finder) never waits on our
    /// renames.
    private func runImmediate(
        _ urls: [URL]?,
        direction: ConversionDirection,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let urls else {
            error.pointee = Self.noFilesError
            return
        }
        let conversion = self.conversion
        let notifications = self.notifications
        let developerLog = self.developerLog
        // What the notification names as its subject, taken from the
        // *pre-rename* names — good enough for identification, and it keeps
        // consecutive notifications textually distinct (identical ones stop
        // bannering — see ``NotificationBanners``, which words it).
        let subject = ServiceSubject(files: urls)
        Task.detached(priority: .userInitiated) {
            // What a service run converts — the selection only — is the
            // conversion's to decide, not this entry point's.
            let result = conversion.runFromService(urls, direction: direction)
            await developerLog.append([.serviceConverted(direction, result)])
            await notifications.reportServiceResult(result, direction: direction, subject: subject)
        }
    }

    private func fileURLs(from pasteboard: NSPasteboard) -> [URL]? {
        let options: [NSPasteboard.ReadingOptionKey: Any] =
            [.urlReadingFileURLsOnly: true]
        guard
            let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                              options: options) as? [URL],
            !urls.isEmpty
        else { return nil }
        return urls
    }
}
