<p align="center"><img src=".github/icon.png" width="128" height="128" alt="JamoMoa"></p>

<h1 align="center">JamoMoa — file name normalization for macOS</h1>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white">
  <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <a href="LICENSE"><img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"></a>
</p>

<p align="center"><a href="https://jamomoa.hobbyworker.me/">Website</a> · <a href="https://hobbyworker.me/en/projects/jamomoa/">Blog</a> · <a href="mailto:support@hobbyworker.me">Contact</a></p>

<p align="center"><b>English</b> · <a href="docs/README.ko.md">한국어</a> · <a href="docs/README.ja.md">日本語</a> · <a href="docs/README.vi.md">Tiếng Việt</a></p>

macOS stores Korean file names with their jamo pulled apart (NFD). Move those files to
another OS or service and the names break, or stop matching in search and sort. JamoMoa
puts them back together into their composed (NFC) form, renaming in place.

It shows you first and changes later. A drop only builds a list, and nothing on disk
changes until you press Compose. Korean isn't the only script that comes apart this way —
Japanese voiced marks (が = か + U+3099) and Vietnamese tone marks (ế = e + U+0302 +
U+0301) are handled the same way.

The source in this repository is MIT licensed. A few parts of the shipped app are not in
it — its icons, one pane of the Settings window and its updates.

## Features

- **Manual Convert** — drop files or folders and the app walks them, listing every item
  with its state (decomposed · composed · plain); only the rows you press are
  composed or decomposed
- **Watched Folders** — new files landing in a folder you've added are composed
  automatically. The folder is kept as a security-scoped bookmark, so it carries over a
  relaunch
- **Compress** — makes a zip whose names read right on Windows too: composed, marked as UTF-8, with `_` in place of
  the characters Windows doesn't allow, and without `.DS_Store` and the like. The files on disk stay as they are
- **Finder services** — Compose · Decompose · Open · Compress from the right-click Services menu
- **Shortcuts** — Compose Files · Decompose Files · Compose Text · Decompose Text
- A Finder-style list (columns, sorting, multiple selection), per-row Quick Action buttons
  of your choosing, and a quick-options bar under each window
- A rename never replaces another item, Compose and Decompose undo each other, and items that
  couldn't be read are reported, not dropped (→ [What it does to your files](#what-it-does-to-your-files))
- Menu-bar app, launch at login, optional Dock icon, global shortcuts, settings export ·
  import · reset, light and dark, four languages (English, Korean, Japanese, Vietnamese)

## What it does to your files

Renaming is the one thing JamoMoa does on disk. It doesn't read or change a file's contents, and it doesn't
delete or move anything. Compress makes a new zip and leaves the originals alone.

- **A rename never replaces another item.** When the new name already belongs to something else, that one rename
  fails and both items stay as they were. On APFS the check and the rename are a single call (`renamex_np` with
  `RENAME_EXCL`); on a volume without that call the app looks first, then renames
- **Compose and Decompose undo each other.** The standard forms (NFC, NFD) replace a few characters with different
  ones for good — the old-form kanji of Japanese names (compatibility ideographs), the ohm sign (Ω). JamoMoa leaves
  those characters as they are and converts the rest of the name around them
- **A file you downloaded is still checked before it first opens.** macOS marks files that come from the internet, and
  renaming one from an app like this takes the mark away. JamoMoa puts it back — the mark then names JamoMoa as the app
  the file came from. Files that had no mark, such as a script you wrote, get none
- **Items that couldn't be read are reported, not dropped**

### Volumes other than a Mac's own disk

Some volumes decide for themselves what form a name is stored in. The app says so in the window, and only when
names on such a volume are in front of you.

| Volume | How macOS keeps names there | What JamoMoa does |
|---|---|---|
| APFS | As written | Compose · Decompose |
| exFAT · FAT (USB sticks, SD cards), an SMB share (a NAS), UDF | Always stored composed, always shown decomposed | Names of files this Mac put there are already composed. Compose stores a name composed again (one that already was doesn't change); Decompose isn't possible, and watched folders leave the names alone |
| Mac OS Extended (HFS+) | Always stored decomposed | Names can't be composed there. Copy the files to the Mac's own disk and the copies' names can be |
| An NFS share | As written — and the composed and the decomposed form of a name are two different names | See below |
| Any other kind — another maker's NTFS driver (Paragon, Tuxera), FUSE, WebDAV | Up to the volume. Where the composed and the decomposed form of a name lead to the same file, some volumes delete the file when just the form of its name is changed | Names are left as they are (see below) |

**Names another device stored decomposed on exFAT, FAT or SMB.** On macOS 27, Compose stores such a name on exFAT
composed; so it does in a folder shared from another Mac's own disk. On FAT and on most SMB shares (a NAS, Windows)
this Mac can't reach the name at all, so Compose fails on it. On a NAS that takes the two forms for one name, and on
exFAT under macOS 26 and earlier, the name may stay decomposed though it is shown as composed. Rename such files on
Windows, or on the device the volume belongs to.

**NFS shares.** On NFS, macOS looks a file up by its decomposed name. So once a name is composed, the file is still
there and Windows and Linux read its name correctly — but it may not show in the Finder on this Mac, and even where it
does, neither the Finder nor most apps can open it. The Manual Convert window says this before you compose, and watched
folders, the Finder services and Shortcuts leave such names alone. Put the folder with the composed file into the
Manual Convert window and decompose the name there, and the file opens again. Connect the share with the `nfc` mount
option (`mount -o nfc`; to make it the default, `nfs.client.mount.options = nfc` in `/etc/nfs.conf` — see
`man mount_nfs`) and macOS sends names composed, so files with composed names open on this Mac too. But names stored
decomposed on the server don't show on this Mac then, so compose them before you connect that way.

**Any other volume.** Where both forms of a name lead to one file, changing one form into the other moves the file
onto itself — and some volumes delete it then. A server connected with rclone did, over FUSE-T 1.2.9 and over macFUSE
5.5.0 alike, and so did exFAT and FAT disks on macOS 14.0. A volume's kind doesn't tell which way it goes, so on a kind
that wasn't measured JamoMoa doesn't change the form of any name, and the window says so. To compose a name there,
rename the file on the device the volume belongs to, or move the file to the Mac's own disk, compose its name and put it
back. A volume that keeps the two forms as two different names is treated just like an NFS share.

**Files Shortcuts can't hand over.** The Shortcuts app can't hand some files over to an app — on macOS 27.3 that was so
for a file whose name is already composed, a file in a folder whose name is composed, and files on NFS; on 27.2, for
files on exFAT too. The action then says it received no files. Convert those in the Manual Convert window or from the
Finder's Services menu.

**What isn't guaranteed.** There is one place the promises above don't reach. When names on such a volume are in front
of you, the app says so there too, behind **Details**.

- **A volume that keeps the composed and the decomposed form of a name as two different names** — typically an NFS
  share connected without `nfc`. It has no `RENAME_EXCL`, so the check and the rename are two calls. If another program
  or another computer creates a file under exactly that name in the instant between them, that file is replaced.
  Without the volume's help this gap can't be closed. It doesn't happen while nothing else is creating files in that
  folder
- **The mark macOS puts on downloaded files, on a volume like that.** It can't be put back on a name that is composed
  there, so the file isn't checked when it is opened somewhere else later

## macOS and the web

The app renames files where they are. The web edition fixes the names by the same rules in a browser, for when
installing an app isn't possible or isn't wanted — at
[hobbyworker.me](https://hobbyworker.me/en/services/jamomoa/).

| Repository | GitHub |
|---|---|
| **JamoMoaApple**<br><img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-0A84FF?logo=apple&logoColor=white"> <img alt="Universal: Apple Silicon + Intel" src="https://img.shields.io/badge/Universal-Apple%20Silicon%20%2B%20Intel-5E5CE6"> <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaApple](https://github.com/hobbyworker/JamoMoaApple) |
| **JamoMoaWeb**<br><img alt="Web Component" src="https://img.shields.io/badge/Web%20Component-custom%20element-29ABE2?logo=webcomponentsdotorg&logoColor=white"> <img alt="TypeScript 6" src="https://img.shields.io/badge/TypeScript-6-3178C6?logo=typescript&logoColor=white"> <img alt="Svelte 5" src="https://img.shields.io/badge/Svelte-5-FF3E00?logo=svelte&logoColor=white"> <img alt="License: MIT" src="https://img.shields.io/badge/license-MIT-yellow"> | [github.com/hobbyworker/JamoMoaWeb](https://github.com/hobbyworker/JamoMoaWeb) |

## Download

Download the DMG from [Releases](https://github.com/hobbyworker/JamoMoaApple/releases/latest), open it and drag
**JamoMoa.app** to Applications. The app keeps itself up to date.

## Requirements

- macOS 14.0 (Sonoma) or later, Apple Silicon and Intel
- Runs in the App Sandbox — it touches only what you drop or pick

## Building

```sh
make build       # the app
make test        # the layers' tests — the app isn't launched
make app-test    # tests that only work inside the app — it launches briefly
make check       # layer boundaries, project file, sandbox, catalogs — after a build
```

Signing and identity settings are not in the repository. Before your first build, copy the
example and fill in your Apple Developer team ID, a name for your build and a bundle ID of
your own. Without that file the build stops at `Unable to open base configuration reference
file ... Signing.xcconfig`.

```sh
cp Signing.xcconfig.example Signing.xcconfig
```

The site address and copyright line are optional. Left empty, the build has no links to a
site and no copyright line. Without icon artwork the app gets the system's generic icon, and
the menu bar a system symbol.

When Xcode opens the project it rewrites the product name inside the shared schemes
(`JamoMoa.xcodeproj/xcshareddata/xcschemes/`) to yours. That is expected; there is no need
to commit it.

## Structure

The rules live in a local Swift package, in modules whose dependencies point inward — a
layer that reaches outward doesn't compile.

```
Packages/JamoMoaKit/
├── Sources/Domain/          normalization plans and their execution, the rules for watched folders and moving settings, the use cases the view models call; a protocol for each thing that reaches the system (Foundation only)
├── Sources/DataLayer/       those protocols on macOS — the POSIX file system (getattrlist · readdir · rename) · FSEvents · security-scoped bookmarks and access · settings, their names and the settings file · file info · copying · zip archives · pasteboard · Finder · Login Items and the Dock · global shortcuts
├── Sources/Presentation/    view models and the values the screens draw, the app's facts (AppInfo) — no wording, no SwiftUI
└── Tests/                   Domain, DataLayer and Presentation tests (Swift Testing) — fakes stand in for the disk and the system; DataLayer's run in temporary folders
JamoMoa/
├── App/                     app shell, composition root, services, Shortcuts, global shortcuts
├── Views/                   SwiftUI — the list window, the Watched Folders window, the Settings window, the menu bar, notification banners; Names.swift words the values; Settings/BrandComposition.swift is what another build adds — Settings panes, rows in the menu and in Settings — none here
└── Resources/               string catalogs, assets, open-source license texts
PackageTranslations/         strings a package has no translation for — copied into its bundle in the built app
JamoMoaTests/                what only works inside the app — ⌘Q against the live menus
scripts/check_layers.py      the layers — what each may import and call (architecture-rules.json), where they are (architecture.json), and where a rule doesn't hold and why (architecture-exceptions.json)
scripts/check.py             what the compiler can't hold, the layers included (make check)
```

`Package.swift` sets the dependencies — DataLayer → Domain ← Presentation. The app target links
them all, but only
`App/CompositionRoot.swift` imports Domain or DataLayer; the screens and the other entry points
(services, Shortcuts) see Presentation alone, and the view models call the Domain's use cases, never
a protocol the data layer implements. Dependencies — the clock, the user's language, the app's facts
among them — are made and handed over by the composition root. The lines a module graph can't draw
are held by `scripts/check_layers.py`, which builds nothing and runs on its own or in `make check`:
the imports (Domain imports Foundation only, Presentation only Domain, Foundation and
Observation, and the app nothing but Presentation outside the composition root) and the calls as
well — Domain and Presentation don't read or write files or settings, don't word anything the user
sees and don't read the clock or the user's language; the screens call no system services and store
no settings beyond their own view state. Where a rule doesn't hold, `architecture-exceptions.json`
names the place and says why.

File names never go through `URL` or `FileManager` — both decompose paths to NFD — so names
are read with `getattrlist` and `readdir`, which return the bytes on disk, and written with the
`rename(2)` family.

Zero warnings under Swift 6 strict concurrency is the bar, and the package and the app targets build
with warnings as errors. Warnings are fixed, not switched off.

## Built with

- [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts) — global shortcuts
