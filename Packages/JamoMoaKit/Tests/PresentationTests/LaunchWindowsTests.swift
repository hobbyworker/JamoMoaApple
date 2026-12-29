import Presentation
import Testing

/// Which windows come up at launch, from what the screens kept at the last quit.
struct LaunchWindowsTests {
    /// Nothing kept — a fresh install, or the launch after a reset — opens the feature windows; only a window known to
    /// have been closed stays closed.
    @Test func featureWindowsOpenUnlessKnownClosed() {
        #expect(LaunchWindows.opens(wasOpen: nil))
        #expect(LaunchWindows.opens(wasOpen: true))
        #expect(!LaunchWindows.opens(wasOpen: false))
    }

    /// The log window comes back only when it was open and developer mode is still on — with nothing kept it stays shut.
    @Test func theLogOpensOnlyWhenItWasOpenInDeveloperMode() {
        #expect(LaunchWindows.opensLog(wasOpen: true, developerMode: true))
        #expect(!LaunchWindows.opensLog(wasOpen: true, developerMode: false))
        #expect(!LaunchWindows.opensLog(wasOpen: nil, developerMode: true))
        #expect(!LaunchWindows.opensLog(wasOpen: false, developerMode: true))
    }
}
