import Domain
import Foundation

/// Which way a conversion goes — the Domain's ``NormalizationDirection``, for the entry points that see only this
/// module.
public nonisolated enum ConversionDirection: Sendable {
    /// NFD → NFC, the app's fix.
    case compose
    /// NFC → NFD, its inverse.
    case decompose

    var normalization: NormalizationDirection {
        switch self {
        case .compose: .compose
        case .decompose: .decompose
        }
    }

    /// `text` in this direction's form — NFC for compose, NFD for decompose. Touches no files.
    public func convert(_ text: String) -> String {
        normalization.apply(to: text)
    }
}

/// What a run without a review step did, in counts — the whole result a Finder service, a Shortcuts intent or a
/// watched folder reports.
public nonisolated struct ConversionResult: Sendable, Equatable {
    /// Eligible items successfully renamed.
    public let convertedCount: Int
    /// Renames attempted and failed (kept their form).
    public let failedCount: Int
    /// Entries the walk couldn't read.
    public let scanFailureCount: Int
    /// Items with nothing to do — neutral, or already in the target form.
    let untouchedCount: Int
    /// Items left as they are because of their volume; the review window says why, and offers what a person may
    /// decide there.
    public let heldBackCount: Int

    init(convertedCount: Int, failedCount: Int, scanFailureCount: Int, untouchedCount: Int, heldBackCount: Int = 0) {
        self.convertedCount = convertedCount
        self.failedCount = failedCount
        self.scanFailureCount = scanFailureCount
        self.untouchedCount = untouchedCount
        self.heldBackCount = heldBackCount
    }

    init(_ result: HeadlessNormalizationResult) {
        self.init(convertedCount: result.convertedCount, failedCount: result.failedCount,
                  scanFailureCount: result.scanFailureCount, untouchedCount: result.untouchedCount,
                  heldBackCount: result.heldBackCount)
    }
}

/// The door the app's entry points without a window (Finder services, Shortcuts intents) convert files through —
/// ``HeadlessNormalizer`` in this module's values, so they need nothing from the Domain.
///
/// Synchronous and IO-bound, like the normalizer: callers hop off the main actor.
public nonisolated struct FileConversion: Sendable {
    private let normalizer: HeadlessNormalizer

    public init(normalizer: HeadlessNormalizer) {
        self.normalizer = normalizer
    }

    /// A Finder service's run — the files it was handed, whose pasteboard URLs carry the same implicit sandbox
    /// extension as a drag and drop. **The selection only, never what is inside it**: a folder among them converts its
    /// own name and nothing under it. A menu click has no review step, and silently rewriting a whole subtree from one
    /// is too much side effect — converting a folder's contents is the review window's (the Open service) or the
    /// Shortcuts action's explicit choice.
    public func runFromService(_ urls: [URL], direction: ConversionDirection) -> ConversionResult {
        ConversionResult(normalizer.run(urls, direction: direction.normalization, recursesIntoFolders: false))
    }

    /// Files another app handed over (a Shortcuts run): each one's sandbox access is held for the whole walk and
    /// rename. Some deliveries need it; for the rest it grants nothing and costs nothing.
    public func runHoldingAccess(_ urls: [URL], direction: ConversionDirection, recursesIntoFolders: Bool)
        -> ConversionResult {
        ConversionResult(normalizer.runHoldingAccess(urls, direction: direction.normalization,
                                                     recursesIntoFolders: recursesIntoFolders))
    }
}
