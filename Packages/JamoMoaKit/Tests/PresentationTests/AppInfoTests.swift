import Foundation
import Presentation
import Testing

/// The app's facts as the screens read them: where the site's pages are for the language the app runs in.
struct AppInfoTests {
    private func info(site: String, localization: String?, copyright: String = "") -> AppInfo {
        AppInfo(displayName: "App", fileStem: "App", version: "1.2.3", build: "7", copyright: copyright,
                bundleIdentifier: "com.example.app", site: site, localization: localization)
    }

    /// English is at the site's root; Korean, Japanese and Vietnamese are under their own prefix. A localization the
    /// site has no pages in, or none at all, reads the root.
    @Test(arguments: [("en", ""), ("ko", "/ko"), ("ja", "/ja"), ("vi", "/vi"), ("fr", ""), (nil, "")] as [(String?, String)])
    func aPageIsInTheLanguageTheAppRunsIn(localization: String?, prefix: String) {
        let info = info(site: "https://example.com", localization: localization)

        #expect(info.page("support")?.absoluteString == "https://example.com\(prefix)/support/")
        #expect(info.localizedHome?.absoluteString == (prefix.isEmpty ? "https://example.com" : "https://example.com\(prefix)/"))
    }

    /// A build that names no site has no page to open, whatever the language.
    @Test(arguments: ["", "   "])
    func aBuildWithoutASiteHasNoPages(site: String) {
        let info = info(site: site, localization: "ko")

        #expect(info.page("support") == nil)
        #expect(info.localizedHome == nil)
    }

    /// The site is taken without the slashes and spaces a build setting may end in, and the copyright without spaces
    /// around it.
    @Test func theSiteAndTheCopyrightAreTrimmed() {
        let info = info(site: " https://example.com// ", localization: "ja", copyright: "  © Example  ")

        #expect(info.page("privacy")?.absoluteString == "https://example.com/ja/privacy/")
        #expect(info.localizedHome?.absoluteString == "https://example.com/ja/")
        #expect(info.copyright == "© Example")
    }
}
