import AppKit
import Domain

/// ``FileRevealing`` in Finder.
@MainActor
public final class FinderRevealing: FileRevealing {
    public init() {}

    public func reveal(_ urls: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(urls.map(Self.withinReach))
    }

    /// The place to show for the item at `url`: the item — or, for one so deep that the system can't be handed its path
    /// (``SystemPath``) and Finder would do nothing, the nearest folder around it that Finder can show.
    nonisolated static func withinReach(_ url: URL) -> URL {
        var place = url
        while SystemPath.isTooLongDecomposed(place.path) { place = place.deletingLastPathComponent() }
        return place
    }
}
