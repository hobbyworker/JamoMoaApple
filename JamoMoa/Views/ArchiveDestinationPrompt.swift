import AppKit
import Presentation
import SwiftUI
import UniformTypeIdentifiers

/// Asks where the next requested archive goes — a save panel as a sheet of the window this is in.
///
/// AppKit's panel: `fileExporter` writes a document it is handed whole, and an archive is made only once its place is
/// known, straight into it. The question waits until the window is on screen: a request from Finder opens the window
/// first (``StatusBarLabel``), and a sheet on a window that isn't there yet would be lost. When the request is what
/// launched the app, it waits for the launch's other windows too, which would cover it.
struct ArchiveDestinationPrompt: NSViewRepresentable {
    let compression: FileCompression
    /// ``FileCompression/isReadyToAsk``, with the launch's windows up — read by the window's body, so a change updates
    /// this view.
    let isReady: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(compression: compression)
    }

    func makeNSView(context: Context) -> NSView {
        let probe = WindowOpenStateTracker.WindowResolvingProbe()
        probe.onWindowChange = { [weak coordinator = context.coordinator] window in
            coordinator?.attach(to: window)
        }
        return probe
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.isReady = isReady
        guard isReady else { return }
        // Not within the update: taking the request changes what the update is drawn from.
        DispatchQueue.main.async { [weak coordinator = context.coordinator] in coordinator?.askIfReady() }
    }

    @MainActor
    final class Coordinator {
        var isReady = false
        private let compression: FileCompression
        private weak var window: NSWindow?
        private let observers = NotificationObservers()

        init(compression: FileCompression) {
            self.compression = compression
        }

        func attach(to window: NSWindow?) {
            guard let window, window !== self.window else { return }
            self.window = window
            observers.removeAll()
            // A window just opened, or one whose other sheet is done.
            observers.add(NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.askIfReady() }
            })
        }

        func askIfReady() {
            guard isReady, let window, window.isVisible, window.attachedSheet == nil,
                  let source = compression.nextToAsk() else { return }
            let panel = NSSavePanel()
            panel.allowedContentTypes = UTType(filenameExtension: compression.archiveExtension).map { [$0] } ?? []
            panel.canCreateDirectories = true
            panel.directoryURL = source.folder
            panel.nameFieldStringValue = compression.suggestedName(for: source, several: String(localized: "Archive"))
            panel.beginSheetModal(for: window) { [compression] response in
                compression.answer(response == .OK ? panel.url : nil, for: source)
            }
        }
    }
}
