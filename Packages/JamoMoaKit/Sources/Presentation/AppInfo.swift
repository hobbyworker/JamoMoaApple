import Foundation

/// The app's facts as the screens show them: its name, version, site and the like. The composition root reads them once
/// from the bundle and the build's settings and hands this over; a screen never reads them itself. Each may be empty,
/// and the screens leave out whatever depends on a missing one.
public nonisolated struct AppInfo: Sendable, Equatable {
    /// The name as the user sees it in menus and sentences — localized when the build gives a localized name.
    public let displayName: String
    /// The name for file names the app suggests (settings export, log export): the same whatever the UI language.
    public let fileStem: String
    /// The marketing version — `nil` when the bundle doesn't say.
    public let version: String?
    /// The build number — `nil` when the bundle doesn't say.
    public let build: String?
    /// The line at the bottom of Settings ▸ About, the same in every language. Empty when the build shows none.
    public let copyright: String
    public let bundleIdentifier: String
    /// The product's site, without a trailing slash — empty when the build names none.
    private let site: String
    /// The site's path prefix for the language the app runs in.
    private let sitePrefix: String

    /// - Parameters:
    ///   - site: the product's site as the build gives it.
    ///   - localization: the localization the app runs in — the bundle's first preferred one.
    public init(displayName: String, fileStem: String, version: String?, build: String?, copyright: String,
                bundleIdentifier: String, site: String, localization: String?) {
        self.displayName = displayName
        self.fileStem = fileStem
        self.version = version
        self.build = build
        self.copyright = copyright.trimmingCharacters(in: .whitespaces)
        self.bundleIdentifier = bundleIdentifier
        var site = site.trimmingCharacters(in: .whitespaces)
        while site.hasSuffix("/") { site.removeLast() }
        self.site = site
        // English is the site's canonical language and sits at the root; the others live under `/ko`, `/ja`, `/vi`.
        sitePrefix = switch localization {
        case "ko": "/ko"
        case "ja": "/ja"
        case "vi": "/vi"
        default: ""
        }
    }

    /// A page of the site in the language the app runs in — `page("support")` is `<site>/ko/support/` for Korean,
    /// `<site>/support/` for English. `nil` when the build names no site.
    public func page(_ path: String) -> URL? {
        guard !site.isEmpty else { return nil }
        return URL(string: "\(site)\(sitePrefix)/\(path)/")
    }

    /// The home page in the language the app runs in: the bare site for English (a home page is written without the
    /// trailing slash), `<site>/ko/` and so on otherwise. `nil` when the build names no site.
    public var localizedHome: URL? {
        guard !site.isEmpty else { return nil }
        return URL(string: sitePrefix.isEmpty ? site : "\(site)\(sitePrefix)/")
    }
}
