import Presentation
import SwiftUI

/// The strip shown where names come from a volume that keeps names another way than a Mac's own disk does: one that
/// decides their form itself, so the app leaves them to it, one where a file with a composed name doesn't open on
/// this Mac, or one where a rename might cost the file. One short line; what that means, what can be done
/// about it and — where there is such a thing — what isn't guaranteed there sit behind **Details**, short enough to
/// take in at a glance, with a link to the rest. Names on a
/// volume that keeps them as a Mac's own disk does never bring it up.
struct KeptFormNotice: View {
    /// Which screen the strip is on — the line it says, and what the details add.
    enum Place {
        /// A list of names to convert.
        case list
        /// A watched folder, whose names are left alone on such a volume.
        case watchedFolder
    }

    let form: KeptForm
    let place: Place
    /// The site's page on such volumes. Nil when the build names no site — the link is then left out.
    let learnMoreURL: URL?
    /// Takes the strip away until it applies again — nil where it stays for as long as it applies.
    var onDismiss: (() -> Void)?

    @State private var showsDetails = false

    var body: some View {
        HStack(spacing: 8) {
            if warns {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } else {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.secondary)
            }
            Text(Self.title(of: form, in: place))
                .font(.callout)
            Button("Details") { showsDetails = true }
                .buttonStyle(.link)
                .popover(isPresented: $showsDetails, arrowEdge: .bottom) {
                    details
                }

            Spacer()

            if let onDismiss {
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .help("Dismiss")
                .accessibilityLabel(Text("Dismiss"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.gray.opacity(0.12))
    }

    /// Whether the strip says what a conversion offered here costs, not just why none is: a list on a volume where a
    /// file with a composed name doesn't open on this Mac.
    private var warns: Bool {
        place == .list && form == .spellingsApart
    }

    /// The strip's one line.
    static func title(of form: KeptForm, in place: Place) -> LocalizedStringKey {
        switch (place, form) {
        case (.watchedFolder, _):       "Names on this volume aren't composed automatically"
        case (.list, .storedDecomposed),
             (.list, .unsafeToRename):  "Some names can't be composed on their volume"
        case (.list, .storedComposed):  "The stored form of some names can't be read"
        case (.list, .spellingsApart):  "Some files won't open on this Mac once their names are composed"
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch form {
            case .storedComposed:
                Text("On a USB stick or an SD card (exFAT, FAT) or a NAS (an SMB share), macOS always stores names composed and shows them decomposed. So this Mac can't tell which form a name there is really stored in.")
                if place == .list {
                    points(
                        "The names of files put there from this Mac are already composed, so leave them as they are. Windows reads them correctly.",
                        "A name another device stored decomposed may fail to compose, or stay decomposed though it is shown as composed. Rename such a file on that device or on Windows.")
                } else {
                    points(
                        "That is why a watched folder leaves such names as they are. To compose them anyway, use the Manual Convert window.",
                        "The names of files put there from this Mac are already composed, so leave them as they are. Windows reads them correctly.")
                }

            case .storedDecomposed:
                Text("This volume is formatted as Mac OS Extended (HFS+), which always stores names decomposed. A name can't be composed while it is here.")
                points(
                    "To compose a name, copy the file to this Mac's own disk and compose the copy's name.",
                    "When files are copied to a USB stick (exFAT, FAT) or a NAS, macOS stores their names composed by itself.")

            case .unsafeToRename:
                Text("On a volume connected through another company's driver (such as Paragon or Tuxera), WebDAV or FUSE, there is no telling beforehand whether a file is safe when its name is composed. Some such volumes delete the file, so names aren't changed here.")
                points(
                    "The files are as they were, and open on this Mac as usual.",
                    "To compose a name, move the file to this Mac's own disk, compose it there and put it back. Renaming it on the device the volume belongs to works too.")

            case .spellingsApart:
                Text("This volume — usually an NFS share — treats the composed and the decomposed form of a name as two names, and macOS looks for a file by the decomposed one. So a file whose name is composed doesn't show in this Mac's Finder, or shows but doesn't open. The file is still there, and Windows and Linux read its name correctly.")
                // A watched folder renames nothing on such a volume: what a rename costs is the list's to tell.
                if place == .list {
                    points(
                        "To undo it, put the folder the file is in into the Manual Convert window and decompose the name.",
                        "With the share connected using the nfc option, files with composed names open on this Mac too. Names left decomposed on the server stop showing then, so compose them first.")
                    notGuaranteed(
                        "On a volume like this, looking for a file with the same name and renaming can't be done in one step. If another program or device creates such a file in between, it is overwritten, so convert while nothing else is using the folder.",
                        "macOS marks files downloaded from the internet and checks them when they are first opened. Composing a name here removes the mark, so make sure first that you trust the file.")
                } else {
                    points(
                        "That is why a watched folder leaves such names as they are. To compose them anyway, use the Manual Convert window.",
                        "With the share connected using the nfc option, files with composed names open on this Mac too. Names left decomposed on the server stop showing then, so compose them first.")
                }
            }

            if let learnMoreURL {
                Link("Learn More", destination: learnMoreURL)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(width: 400, alignment: .leading)
    }

    /// What the app's promises don't cover on this volume, set apart under its own heading: said where it applies,
    /// and nowhere else.
    private func notGuaranteed(_ texts: LocalizedStringKey...) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
                .padding(.bottom, 4)
            Text("What isn't guaranteed")
                .fontWeight(.semibold)
            points(texts)
        }
    }

    private func points(_ texts: LocalizedStringKey...) -> some View {
        points(texts)
    }

    private func points(_ texts: [LocalizedStringKey]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(texts.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•")
                    Text(texts[index])
                }
            }
        }
    }
}
