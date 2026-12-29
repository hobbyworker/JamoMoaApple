import Presentation
import SwiftUI

// Every name and picture the user sees for a Presentation value — the catalog's keys for them live here, and the
// view models hand over values, not words.

extension QuickOptionItem {
    /// Row label, reusing the exact `Localizable.xcstrings` key each control
    /// already uses in its Settings pane. (`alwaysOnTop` and
    /// `watchedAlwaysOnTop` share a label on purpose — which window they pin
    /// is unambiguous from the bar/tab they appear in.)
    var title: LocalizedStringKey {
        switch self {
        case .addFolderContents:  "Add folder contents too"
        case .alwaysOnTop:        "Always on top"
        case .composeName:        "Compose name"
        case .includeExtension:   "Include extension"
        case .rowActions:         "Buttons shown"
        case .watchedAlwaysOnTop: "Always on top"
        case .watchedRowActions:  "Buttons shown"
        }
    }

    /// The Features-pane section the option lives under, reusing the exact
    /// section-header keys — what ``QuickOptionSectionLabel`` shows.
    var sectionTitle: LocalizedStringKey {
        switch self {
        case .addFolderContents:              "Import"
        case .alwaysOnTop:                    "Window"
        case .composeName, .includeExtension: "Copying file name"
        case .rowActions:                     "Quick Actions"
        case .watchedAlwaysOnTop:             "Window"
        case .watchedRowActions:              "Quick Actions"
        }
    }
}

extension RowAction {
    /// The chip glyph in ``RowActionsEditor``. The three icon actions reuse
    /// the exact symbols the table row draws, so the editor reads as a
    /// preview of the column rather than a legend for it; `convert` gets a
    /// merge arrow standing in for its text button (Compose/Decompose).
    var symbol: String {
        switch self {
        case .convert:        "arrow.triangle.merge"
        case .copyName:       "doc.on.doc"
        case .revealInFinder: "magnifyingglass"
        case .remove:         "xmark.circle.fill"
        }
    }

    /// The button's name — **worded exactly as the row button's own tooltip
    /// words it**, including the copy button's two forms, so hovering a chip
    /// and hovering the real button never disagree. "Copy composed name" is
    /// the feature's name, so the editor must not invent a shorter one.
    /// `convert` joins both directions because the row shows whichever one
    /// applies.
    ///
    /// Resolved to a `String` rather than kept as a `LocalizedStringKey`
    /// because the copy case picks between two keys at runtime; the chip
    /// passes the result straight to `.help` / `.accessibilityLabel`, which
    /// is correct for already-localized text.
    ///
    /// The chips stay icon-only on purpose: abbreviated captions like "변환"
    /// aren't the buttons' real names, so the tooltip carries the proper
    /// wording instead.
    func localizedName(copiesComposedName: Bool) -> String {
        switch self {
        case .convert:
            String(localized: "Compose or Decompose")
        case .copyName:
            copiesComposedName
                ? String(localized: "Copy composed name")
                : String(localized: "Copy name as on disk")
        case .revealInFinder:
            String(localized: "Show in Finder")
        case .remove:
            String(localized: "Remove from list")
        }
    }
}

extension ServiceSubject {
    /// A service banner's subtitle: the single file's name verbatim, or "first and N more".
    var text: String {
        otherCount == 0 ? firstName : String(localized: "\(firstName) and \(otherCount) more")
    }
}

extension ConversionResult {
    /// "3 composed, 1 failed, 1 unreadable" — zero-count fragments are
    /// dropped, and the rest are set apart by the language's own mark; a run that found nothing eligible says so
    /// explicitly. Names
    /// left for a person to decide, and names whose conversion can't be seen
    /// on their volume, are counted last, with where to look. Each
    /// fragment goes through `String(localized:)` (runtime-assembled strings
    /// don't localize on their own). `nonisolated`: pure string assembly, also
    /// called from intent contexts.
    nonisolated func summary(_ direction: ConversionDirection) -> String {
        var parts: [String] = []
        if convertedCount > 0 {
            let converted = switch direction {
            case .compose:   String(localized: "\(convertedCount) composed")
            case .decompose: String(localized: "\(convertedCount) decomposed")
            }
            parts.append(converted)
        }
        if failedCount > 0 {
            parts.append(String(localized: "\(failedCount) failed"))
        }
        if scanFailureCount > 0 {
            parts.append(String(localized: "\(scanFailureCount) unreadable"))
        }
        if heldBackCount > 0 {
            parts.append(String(localized: "\(heldBackCount) left as is — see the Manual Convert window"))
        }
        if parts.isEmpty {
            return switch direction {
            case .compose:   String(localized: "Nothing to compose")
            case .decompose: String(localized: "Nothing to decompose")
            }
        }
        // The counts are set apart as the language sets a list's items apart — a comma, or Japanese's own.
        return parts.joined(separator: String(localized: ", "))
    }
}

extension FailureReason {
    /// Why something didn't go through: the app's own sentence for every cause it knows — it says what to do where
    /// there is something — and what the system said, as the system said it, for the rest.
    var text: String {
        switch cause {
        case .nameIsTaken:
            String(localized: "Another item here already has this name. Rename or move one of them, then try again.")
        case .mayLoseItem:
            String(localized: "A rename on this volume could lose the file, so the name was left as it is. Rename it on the device the volume belongs to.")
        case .nameOutOfReach:
            String(localized: "It shows in its folder, but this Mac can't find it by this name. Another device seems to have stored the name decomposed. Rename it on that device or on Windows.")
        case .losesDownloadMark:
            String(localized: "The name was left as it was: macOS's check of this download couldn't be kept.")
        case .losesForkOrAttribute:
            String(localized: "It wasn't copied: this volume can't store a resource fork or an extended attribute that comes with the file.")
        case .losesLink:
            String(localized: "It wasn't copied: this volume can't store a symbolic link.")
        case .goesIntoItself:
            String(localized: "A folder can't be copied into itself.")
        case .hasNoContents:
            String(localized: "A socket, a pipe or a device file has nothing in it to put in a zip.")
        case .notAllowed:
            String(localized: "It's locked, or you don't have permission.")
        case .volumeIsReadOnly:
            String(localized: "The volume is read-only.")
        case .notFound:
            String(localized: "The item isn't there. It may have been moved or deleted.")
        case .noSpace:
            String(localized: "There's no space left.")
        case .nameTooLong:
            String(localized: "The name or the path is too long.")
        case .tooLarge:
            String(localized: "The file is too large for this volume.")
        case .inUse:
            String(localized: "Another app is using it. Try again in a moment.")
        case .unreachable:
            String(localized: "The volume can't be reached. Check the connection to the server or the disk.")
        case .deviceError:
            String(localized: "The disk or the server reported an error. Check it and its connection.")
        case nil:
            systemText
        }
    }
}

extension WatchedFolderCoordinator.Activity.Kind {
    /// One line of a watched folder's activity feed.
    var text: String {
        switch self {
        case .composed(let oldName, let newName):
            String(localized: "Composed: \(oldName) → \(newName)")
        case .composeFailed(let name, let reason):
            String(localized: "Compose failed: \(name) — \(reason.text)")
        case .copied(let count, let folderName):
            String(localized: "Copied \(count) item(s) into \(folderName)")
        case .leftOutOfCopy(let count):
            String(localized: "\(count) socket, pipe or device file(s) have nothing in them, and weren't copied.")
        case .copyFailed(let name, let reason):
            String(localized: "Copy failed: \(name) — \(reason.text)")
        }
    }
}

extension DeveloperLogLine {
    /// The line as the developer log keeps it.
    var text: String {
        switch self {
        case .copied(let original, let copied):
            String(localized: "Copied: [\(original)] → [\(copied)]")
        case .composed(let from, let to):
            String(localized: "Composed: \(from) → \(to)")
        case .decomposed(let from, let to):
            String(localized: "Decomposed: \(from) → \(to)")
        case .composeFailed(let path, let reason):
            String(localized: "Compose failed: \(path) — \(reason.text)")
        case .decomposeFailed(let path, let reason):
            String(localized: "Decompose failed: \(path) — \(reason.text)")
        case .couldNotAddWatchedFolder(let path, let reason):
            String(localized: "Couldn't add watched folder: \(path) — \(reason.text)")
        case .watchedFolderUnavailable(let path, let reason):
            String(localized: "Watched folder unavailable: \(path) — \(reason.text)")
        case .watchedFolderNotFollowed(let path):
            String(localized: "Watched folder not followed: \(path)")
        case .activity(let kind):
            kind.text
        case .intentConverted(.compose, let result):
            String(localized: "Intent compose: \(result.summary(.compose))")
        case .intentConverted(.decompose, let result):
            String(localized: "Intent decompose: \(result.summary(.decompose))")
        case .serviceConverted(.compose, let result):
            String(localized: "Service compose: \(result.summary(.compose))")
        case .serviceConverted(.decompose, let result):
            String(localized: "Service decompose: \(result.summary(.decompose))")
        case .compressed(let path):
            String(localized: "Compressed: \(path)")
        case .compressFailed(let path, let reason):
            String(localized: "Compress failed: \(path) — \(reason.text)")
        case .notificationWithheld(let direction, let result):
            String(localized: "Notification suppressed (permission denied): \(result.summary(direction))")
        }
    }
}

extension SettingsProblem {
    /// The alert's title — what didn't go through.
    var title: String {
        switch self {
        case .couldNotSetLoginItem: String(localized: "Couldn't Change Launch at Login")
        case .nothingToExport: String(localized: "No Settings to Export")
        case .couldNotExport: String(localized: "Couldn't Export Settings")
        case .couldNotReadImport, .notASettingsFile: String(localized: "Couldn't Import Settings")
        case .couldNotRelaunch: String(localized: "Couldn't Relaunch")
        }
    }

    /// The alert's text: what the user can do about it where there is something, and why it didn't go through.
    var message: String {
        switch self {
        case .couldNotSetLoginItem(let reason):
            String(localized: "macOS didn't accept the change. You can also set it in System Settings, under Login Items.")
                + "\n\n" + reason.text
        case .nothingToExport:
            String(localized: "No setting has been changed yet, so there is nothing to put in a file.")
        case .couldNotExport(let reason), .couldNotReadImport(let reason):
            reason.text
        case .notASettingsFile:
            String(localized: "The file you chose isn't a settings file.")
        case .couldNotRelaunch(let reason):
            String(localized: "To apply the change, quit the app and open it again.") + "\n\n" + reason.text
        }
    }
}

extension WatchedFolderCoordinator.AddFailure {
    /// The alert's title, naming the folder.
    var title: String {
        String(localized: "Couldn't Add “\(folderName)”")
    }

    /// Why it can't be added.
    var message: String {
        reason.text
    }
}
