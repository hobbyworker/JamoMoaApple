import AppKit
import Presentation
import Testing
@testable import JamoMoa

/// ⌘Q closes the front window instead of quitting the app, and appears on no
/// menu while doing it — see ``CommandQShortcut``.
///
/// The menu assertions run against the **live** `NSApp.mainMenu`, which is
/// the point: `NSApplication.sendEvent` dispatches ⌘ chords by asking that
/// menu to `performKeyEquivalent`, and it does so whether or not the menu bar
/// is on screen. With the Dock icon turned off the app runs as a menu-bar
/// accessory with no visible app menu, so *that invisible menu* was the thing
/// quitting the app out from under Manual Convert / Watched Folders /
/// Settings, and it is the only place a regression could reintroduce it. A
/// test over a synthetic `NSMenu` would prove nothing about it.
///
/// `JamoMoaTests` is hosted by the app (`TEST_HOST`), so these run inside the
/// real process after `applicationDidFinishLaunching`.
@MainActor
struct CommandQTests {
    /// SwiftUI populates the main menu during launch, but the exact runloop
    /// turn isn't contractual — poll briefly rather than race it.
    private func mainMenu() async throws -> NSMenu {
        for _ in 0..<50 {
            if let menu = NSApp.mainMenu, !menu.items.isEmpty { return menu }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw MainMenuUnavailable()
    }

    private struct MainMenuUnavailable: Error {}

    /// Every item reachable from the main menu, submenus included.
    private func allItems(of menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item in
            [item] + (item.submenu.map(allItems(of:)) ?? [])
        }
    }

    private func localized(_ value: String.LocalizationValue) -> String {
        String(localized: value, bundle: .main)
    }

    /// ⌘Q is displayed nowhere. It is not the Quit item's shortcut, and it
    /// is deliberately not advertised as a close-window shortcut either —
    /// macOS's is ⌘W, which **already closes these windows** even though no
    /// menu item shows it (measured by hand). The chord lives in
    /// ``CommandQShortcut``, off the menus entirely.
    ///
    /// Note what this test can and cannot say: it proves no menu *displays*
    /// ⌘Q. Whether a chord actually fires is a different question, and only
    /// pressing it answers that.
    @Test
    func noMenuDisplaysCommandQ() async throws {
        let menu = try await mainMenu()
        let items = allItems(of: menu)
        // Guard against a vacuous pass: an unbuilt menu would satisfy the
        // assertion below for the wrong reason.
        #expect(items.count > 1)

        let commandQ = items.filter {
            $0.keyEquivalent.lowercased() == "q"
                && $0.keyEquivalentModifierMask == .command
        }
        #expect(
            commandQ.isEmpty,
            "⌘Q should appear on no menu item, but is on: \(commandQ.map(\.title))"
        )
    }

    /// The monitor fires on ⌘Q and nothing adjacent, real `NSEvent`s in —
    /// the rule itself is ``CommandQChord``'s and tested without the app
    /// (`CommandQChordTests`); this pins the event's way to it, capsLock
    /// above all (it rides in `.deviceIndependentFlagsMask` but composes no
    /// chord), alongside the rule's own cases: a Korean input method (the Q
    /// position reports `ㅂ`) and the two Dvorak rows, where the
    /// physical-key fallback must **not** reach a Latin layout.
    ///
    /// Every case carries its **real** key code. Passing `qKeyCode` for all
    /// of them would let the ⌘W row match through the physical-key fallback
    /// and pass for the wrong reason.
    @Test
    func matchesOnlyPlainCommandQ() throws {
        let qKey = CommandQChord.qKeyCode      // kVK_ANSI_Q
        let wKey: UInt16 = 0x0D                // kVK_ANSI_W
        let quoteKey: UInt16 = 0x27            // kVK_ANSI_Quote

        let cases: [(String, NSEvent.ModifierFlags, String, UInt16, Bool)] = [
            ("⌘Q", .command, "q", qKey, true),
            ("⌘Q (uppercase)", .command, "Q", qKey, true),
            ("⌘Q (Korean IME — the character arrives as ㅂ)", .command, "ㅂ", qKey, true),
            ("⌘Q (Russian layout — the character arrives as й)", .command, "й", qKey, true),
            ("⇪⌘Q (capsLock composes no chord)", [.command, .capsLock], "q", qKey, true),
            // Latin layouts match on the character, so the chord follows the
            // letter — and the ANSI Q position, which types something else
            // there, stays out of it.
            ("Dvorak — the key that types q", .command, "q", quoteKey, true),
            ("Dvorak — the ANSI Q position, which types '", .command, "'", qKey, false),
            ("⇧⌘Q", [.command, .shift], "q", qKey, false),
            ("⌥⌘Q", [.command, .option], "q", qKey, false),
            ("⌃⌘Q", [.command, .control], "q", qKey, false),
            ("⌘W", .command, "w", wKey, false),
            ("bare q", [], "q", qKey, false),
        ]
        for (name, modifiers, characters, keyCode, expected) in cases {
            let event = try #require(
                NSEvent.keyEvent(
                    with: .keyDown,
                    location: .zero,
                    modifierFlags: modifiers,
                    timestamp: 0,
                    windowNumber: 0,
                    context: nil,
                    characters: characters,
                    charactersIgnoringModifiers: characters,
                    isARepeat: false,
                    keyCode: keyCode
                )
            )
            #expect(CommandQShortcut.matches(event) == expected, "\(name)")
        }
    }

    /// The shortcut moves; the Quit *item* must not disappear. Removing it
    /// would leave `.regular` mode (Dock icon on) with no menu-bar way out,
    /// which every Mac app is expected to have.
    @Test
    func appMenuStillOffersQuitWithoutAShortcut() async throws {
        let menu = try await mainMenu()
        let appMenu = try #require(menu.items.first?.submenu)
        let title = localized("Quit \(CompositionRoot.appInfo(of: .main).displayName)")
        let quit = try #require(
            appMenu.items.first { $0.title == title },
            "no Quit item titled \(title) in the app menu"
        )
        #expect(quit.keyEquivalent.isEmpty)
    }

    /// A window that can't be closed is left alone — sheets and modal
    /// `NSAlert`s are key while they're up and have no close button, and
    /// `performClose` on one of those only beeps.
    @Test
    func closeSkipsWindowsThatCannotBeClosed() {
        let closable = SpyWindow(styleMask: [.titled, .closable])
        let fixed = SpyWindow(styleMask: [.borderless])
        defer {
            closable.close()
            fixed.close()
        }

        #expect(WindowCommands.close(closable))
        #expect(!WindowCommands.close(fixed))
        #expect(!WindowCommands.close(nil))

        #expect(closable.wasAskedToClose)
        #expect(!fixed.wasAskedToClose)
    }

    /// Records whether `performClose` actually reached the window, without
    /// needing it on screen or key. Returning `true` lets the close proceed
    /// (a `false` return makes AppKit beep).
    private final class SpyWindow: NSWindow, NSWindowDelegate {
        var wasAskedToClose = false

        init(styleMask: NSWindow.StyleMask) {
            super.init(
                contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                styleMask: styleMask,
                backing: .buffered,
                defer: true
            )
            // Programmatically created `NSWindow`s default to
            // `isReleasedWhenClosed = true`, which under ARC over-releases
            // the moment `performClose` lands — the test process crashes
            // rather than failing an expectation.
            isReleasedWhenClosed = false
            delegate = self
        }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            wasAskedToClose = true
            return true
        }
    }
}
