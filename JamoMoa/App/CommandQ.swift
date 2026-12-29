//
//  CommandQ.swift
//  JamoMoa — App
//
//  ⌘Q catches the front window and closes it. It does not quit.
//
//  Why: this is a menu-bar (accessory) app — the status item is the app, and
//  windows are ordinary work surfaces that come and go. But the moment a
//  window takes key, the standard app menu comes alive and its Quit item
//  binds ⌘Q, so a chord the user means as "put this window away" ends the
//  whole app: watches stop, the status item disappears, the summon hotkeys
//  die. The muscle memory is kept and only its scope shrinks.
//
//  Quitting is a click — the status item's **Quit**, and (with the Dock icon
//  on) the app menu's **Quit JamoMoa**, which `QuitMenuItem` re-declares
//  with no key equivalent.
//

import AppKit
import Presentation

/// ⌘Q — intercepted before any menu sees it.
///
/// **Why this is an event monitor and not a menu item.** Binding a shortcut
/// in SwiftUI means declaring a `Button(…).keyboardShortcut("q")`, which
/// necessarily *shows* ⌘Q somewhere (e.g. a **Close Window ⌘Q** row in the
/// Window menu). That would advertise ⌘Q as this app's close-window
/// shortcut, which macOS's is not (it's ⌘W), so the menus stay standard and
/// the chord is caught down here instead, where it still closes the window.
/// Net effect: **no menu in this app displays ⌘Q at all**, and no
/// close-window *command* was added — there is no File menu here at all,
/// because SwiftUI only generates `File ▸ Close` for `WindowGroup` scenes
/// and these are singleton `Window` scenes.
///
/// **⌘W already closes these windows, menu item or not** — verified by
/// raising each window and pressing the chord: Manual Convert, Watched
/// Folders and Settings all closed, the app survived. (Dumping the main menu
/// proves only that no *item* displays a shortcut; it says nothing about
/// whether the chord works.) So ⌘Q is not taking the close-window shortcut's
/// place — it is an extra on top of the one macOS already provides, which is
/// the strongest form of the argument for not advertising it as *the* close
/// shortcut.
///
/// A **local** monitor, so this is only ever our own key events — no
/// accessibility or input-monitoring entitlement, unlike a global monitor or
/// a `CGEventTap`. Safe under the sandbox and asking for no permission — the
/// same reasoning that picked Carbon over `CGEventTap` in ``SummonShortcut``.
@MainActor
enum CommandQShortcut {
    /// Installed from `applicationDidFinishLaunching`. Never removed — it
    /// lives as long as the app.
    static func install() {
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Swallow only when a window actually went. Otherwise hand the
            // event back: nothing else claims ⌘Q, so it falls through to
            // the same no-op it would have been, and a modal alert isn't
            // left wondering where its keystroke went.
            guard matches(event), WindowCommands.closeFront() else { return event }
            return nil
        }
    }

    /// Whether this key press is ⌘Q — decided by ``CommandQChord`` (Presentation, tested there); this only turns the
    /// event into its values.
    ///
    /// **Only the four chord modifiers are handed over**, not
    /// `.deviceIndependentFlagsMask`: that mask also carries capsLock, fn and
    /// numericPad, and a user with **capsLock on** would otherwise lose the
    /// shortcut with nothing on screen to explain it.
    nonisolated static func matches(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return false }
        let flags = event.modifierFlags
        var modifiers: CommandQChord.Modifiers = []
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        return CommandQChord.matches(modifiers: modifiers, typed: event.charactersIgnoringModifiers ?? "",
                                     keyCode: event.keyCode)
    }
}
