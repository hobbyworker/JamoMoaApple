import AppIntents
import Foundation
import Presentation

/// Thrown only for structurally broken input. Per-item rename failures are
/// *returned* (counts + dialog), never thrown — a Shortcuts loop over 500
/// files must not abort at item 3.
enum NormalizationIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// No file reached the app: none was chosen, or Shortcuts couldn't hand over the ones that were — for a path with
    /// a composed name in it, and on some volumes, it can't make a file reachable for the app, and the value arrives
    /// empty.
    case noFilesReceived

    var localizedStringResource: LocalizedStringResource {
        "The app received no files. If you did choose some, Shortcuts couldn't hand them over — that happens with a file whose name is already composed, a file in a folder whose name is composed, and files on some volumes, NFS among them. Convert those in the Manual Convert window or from the Finder's Services menu."
    }
}

/// Shared body of the two file intents — they differ only in direction and
/// wording. Returns the run's result for the caller to wrap.
///
/// Shortcuts hands sandbox-extended URLs; holding their access is required for
/// some delivery paths and harmless for the rest, and must span the whole
/// build+rename run — ``FileConversion/runHoldingAccess(_:direction:recursesIntoFolders:)``.
private func runFileIntent(
    files: [IntentFile]?,
    direction: ConversionDirection,
    recursesIntoFolders: Bool,
    conversion: FileConversion
) async throws -> ConversionResult {
    let urls = (files ?? []).compactMap(\.fileURL)
    guard !urls.isEmpty else { throw NormalizationIntentError.noFilesReceived }

    return await Task.detached(priority: .userInitiated) {
        conversion.runHoldingAccess(urls, direction: direction, recursesIntoFolders: recursesIntoFolders)
    }.value
}

/// Shortcuts action: rename the given files/folders to precomposed (NFC)
/// form — the same fix the app's Compose button applies, headless.
struct ComposeFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Compose Files"
    static let description = IntentDescription(
        "Renames the given files and folders to precomposed (NFC) Unicode form.")
    /// Headless: macOS background-launches the app to run this; no window.
    static let openAppWhenRun = false

    // Files *and* folders. A folder is a `public.item` too, yet the editor's
    // picker offers folders only when a folder type is named. (The UTType-based
    // `supportedContentTypes:` overload is macOS 15+.)
    //
    // Optional, so that the intent runs when the files don't arrive: a required
    // parameter that arrives empty is asked for again by the system, fails the
    // same way, and the run ends with the system's own error, which says only
    // that it couldn't talk to the app. Here the intent says what happened
    // (``NormalizationIntentError/noFilesReceived``). A field left empty gets
    // the same answer; to be asked at each run, the field is set to ask.
    @Parameter(title: "Files", supportedTypeIdentifiers: ["public.item", "public.folder"])
    var files: [IntentFile]?

    /// The review window has a quick option for this; an intent has no review
    /// step, so the choice is an explicit, visible parameter instead.
    /// Defaults to **off** to match the Finder services' selection-only
    /// semantics (a folder converts its own name) — recursing into a subtree
    /// is the opt-in, not the surprise.
    @Parameter(title: "Include Folder Contents", default: false)
    var includesFolderContents: Bool

    /// Registered by the composition root at launch — the system makes the
    /// intent, so this is the one way in.
    @Dependency private var conversion: FileConversion
    @Dependency private var developerLog: DeveloperLog

    static var parameterSummary: some ParameterSummary {
        Summary("Compose \(\.$files)") {
            \.$includesFolderContents
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let result = try await runFileIntent(
            files: files, direction: .compose,
            recursesIntoFolders: includesFolderContents, conversion: conversion)
        await developerLog.append([.intentConverted(.compose, result)])
        return .result(
            value: result.convertedCount,
            dialog: IntentDialog(stringLiteral: result.summary(.compose)))
    }
}

/// Shortcuts action: the inverse — rename to decomposed (NFD) form.
struct DecomposeFilesIntent: AppIntent {
    static let title: LocalizedStringResource = "Decompose Files"
    static let description = IntentDescription(
        "Renames the given files and folders to decomposed (NFD) Unicode form.")
    static let openAppWhenRun = false

    // Files *and* folders, and optional — as in ``ComposeFilesIntent``.
    @Parameter(title: "Files", supportedTypeIdentifiers: ["public.item", "public.folder"])
    var files: [IntentFile]?

    /// Defaults to off, matching the Finder services' selection-only
    /// semantics (same rationale as ``ComposeFilesIntent``).
    @Parameter(title: "Include Folder Contents", default: false)
    var includesFolderContents: Bool

    @Dependency private var conversion: FileConversion
    @Dependency private var developerLog: DeveloperLog

    static var parameterSummary: some ParameterSummary {
        Summary("Decompose \(\.$files)") {
            \.$includesFolderContents
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let result = try await runFileIntent(
            files: files, direction: .decompose,
            recursesIntoFolders: includesFolderContents, conversion: conversion)
        await developerLog.append([.intentConverted(.decompose, result)])
        return .result(
            value: result.convertedCount,
            dialog: IntentDialog(stringLiteral: result.summary(.decompose)))
    }
}
