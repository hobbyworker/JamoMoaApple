@testable import Domain
import Fakes
import Foundation
import Testing

/// The rules that used to live with the screens: merging a new walk into the
/// list, which items a direction can take, what a name copy holds, and text
/// normalization.
struct NormalizationRulesTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    private func item(_ path: String, isDirectory: Bool = false) -> NormalizationItem {
        NormalizationItem(id: UUID(), url: URL(fileURLWithPath: path), rawName: (path as NSString).lastPathComponent,
                          isDirectory: isDirectory)
    }

    private func failure(_ path: String) -> ScanFailure {
        ScanFailure(path: path, failure: FileFailure.fake(.fileReadNoPermission))
    }

    @Test func mergingSkipsWhatIsListedAndAppendsTheRest() {
        let listed = NormalizationPlan(items: [item("/a/\(nfd).txt")])
        let walked = NormalizationPlan(items: [item("/a/\(nfd).txt"), item("/b/\(nfd).txt")])

        let merged = listed.merging(walked, walkedRoots: [URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b")])

        #expect(merged.items.map(\.url.path) == ["/a/\(nfd).txt", "/b/\(nfd).txt"])
        #expect(merged.items[0].id == listed.items[0].id)   // the listed row kept, not replaced
    }

    /// Where the two spellings of a name are two names, a file of the other spelling is another file: it joins the
    /// list, and a folder of the other spelling isn't the one an item is in.
    @Test func whereSpellingsAreKeptApartTheOtherSpellingIsAnotherPlace() {
        func item(_ path: String, isDirectory: Bool = false) -> NormalizationItem {
            NormalizationItem(id: UUID(),
                              url: URL(fileURLWithPath: "/").entry(named: String(path.dropFirst()), isDirectory: isDirectory),
                              rawName: (path as NSString).lastPathComponent, isDirectory: isDirectory,
                              nameKeeping: .spellingsApart)
        }
        let listed = NormalizationPlan(items: [item("/nfs/\(nfd).txt")])
        let walked = NormalizationPlan(items: [item("/nfs/\(nfd).txt"), item("/nfs/\(nfc).txt")])
        let merged = listed.merging(walked, walkedRoots: [URL(fileURLWithPath: "/nfs")])
        #expect(merged.items.map { Array($0.rawName.unicodeScalars) }
            == [Array("\(nfd).txt".unicodeScalars), Array("\(nfc).txt".unicodeScalars)])

        let folder = item("/nfs/\(nfd)", isDirectory: true)
        let inside = item("/nfs/\(nfd)/a.txt")
        let elsewhere = item("/nfs/\(nfc)/a.txt")
        let plan = NormalizationPlan(items: [inside, folder, elsewhere])
        #expect(plan.outermostItems(among: Set(plan.items.map(\.id))).map(\.id) == [folder.id, elsewhere.id])
    }

    @Test func walkingARootAgainRetriesItsFailures() {
        let listed = NormalizationPlan(items: [], scanFailures: [
            failure("/a"), failure("/a/locked"), failure("/b/locked"),
        ])
        let walked = NormalizationPlan(items: [], scanFailures: [failure("/a/still"), failure("/b/locked")])

        let merged = listed.merging(walked, walkedRoots: [URL(fileURLWithPath: "/a")])

        // Under the walked root, the old failures give way to the walk's own;
        // elsewhere they stay, and a failure isn't listed twice.
        #expect(merged.scanFailures.map(\.path) == ["/b/locked", "/a/still"])
    }

    @Test func eligibleIDsFollowPlanOrderAndTheDirection() {
        let decomposed = item("/x/\(nfd)-1.txt")
        let composed = item("/x/\(nfc).txt")
        let plain = item("/x/plain.txt")
        let later = item("/x/\(nfd)-2.txt")
        let plan = NormalizationPlan(items: [decomposed, composed, plain, later])
        let all = Set(plan.items.map(\.id))

        #expect(plan.eligibleIDs(among: all, for: .compose) == [decomposed.id, later.id])
        #expect(plan.eligibleIDs(among: all, for: .decompose) == [composed.id])
        #expect(plan.eligibleIDs(among: [later.id, plain.id], for: .compose) == [later.id])
    }

    @Test func aDirectionAcceptsOnlyTheOtherForm() {
        let decomposed = item("/x/\(nfd).txt")
        let composed = item("/x/\(nfc).txt")
        let plain = item("/x/plain.txt")
        #expect(NormalizationDirection.compose.accepts(decomposed))
        #expect(!NormalizationDirection.compose.accepts(composed))
        #expect(!NormalizationDirection.compose.accepts(plain))
        #expect(NormalizationDirection.decompose.accepts(composed))
        #expect(!NormalizationDirection.decompose.accepts(decomposed))
        #expect(!NormalizationDirection.decompose.accepts(plain))
    }

    /// Where a rename from one spelling of a name to the other might cost the file nothing is converted, by a person or
    /// by a run nobody reviews: the item says its name is left as it is — a composed one has nothing to say.
    @Test func aNameWhoseRenameMightCostTheFileGoesNeitherWay() {
        var left = NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/fuse/\(nfd).txt"), rawName: "\(nfd).txt",
                                     isDirectory: false, nameKeeping: .unsafeToRename)
        #expect(left.isLeftForSafety)
        #expect(!left.formIsUnreadable)
        #expect(!left.staysDecomposed)
        #expect(!left.formDecidesReach)
        #expect(!NormalizationDirection.compose.accepts(left))
        #expect(!NormalizationDirection.compose.acceptsUnreviewed(left))
        #expect(NormalizationDirection.compose.concerns(left))              // it has the form, whatever its volume allows
        #expect(!NormalizationDirection.decompose.concerns(left))

        left.state = .composed
        #expect(!left.isLeftForSafety)
        #expect(!NormalizationDirection.decompose.accepts(left))
        #expect(NormalizationPlan(items: [left]).composableCount == 0)
        #expect(NormalizationPlan(items: [left]).decomposableCount == 0)
        #expect(!item("/x/\(nfd).txt").isLeftForSafety)      // a Mac's own disk
    }

    /// On a volume that stores every name composed a name reads decomposed whatever is stored: it can be composed —
    /// stored composed again — and, composed, can't be taken apart.
    @Test func aNameItsVolumeStoresComposedCanBeComposedAndNeverDecomposed() {
        var kept = NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/usb/\(nfd).txt"), rawName: "\(nfd).txt",
                                     isDirectory: false, nameKeeping: .composed)
        #expect(kept.state == .decomposed)
        #expect(kept.formIsUnreadable)
        #expect(!kept.staysDecomposed)
        #expect(NormalizationDirection.compose.accepts(kept))

        kept.state = .composed
        #expect(!kept.formIsUnreadable)
        #expect(!NormalizationDirection.decompose.accepts(kept))

        let plan = NormalizationPlan(items: [kept, item("/x/\(nfc).txt")])
        #expect(plan.decomposableCount == 1)                 // the one on an ordinary volume
        #expect(!item("/x/\(nfd).txt").formIsUnreadable)      // an ordinary volume's decomposed name is read as it is
    }

    /// On a volume that stores every name decomposed nothing is offered: the name reads as it is stored, and stays so.
    @Test func aNameItsVolumeStoresDecomposedGoesNeitherWay() {
        let kept = NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/hfs/\(nfd).txt"), rawName: "\(nfd).txt",
                                     isDirectory: false, nameKeeping: .decomposed)
        #expect(kept.state == .decomposed)
        #expect(kept.staysDecomposed)
        #expect(!kept.formIsUnreadable)
        #expect(!NormalizationDirection.compose.accepts(kept))
        #expect(!NormalizationDirection.decompose.accepts(kept))

        let plan = NormalizationPlan(items: [kept, item("/x/\(nfd).txt")])
        #expect(plan.composableCount == 1)                   // the one on an ordinary volume
        #expect(!item("/x/\(nfd).txt").staysDecomposed)
    }

    /// Where the two spellings of a name are two names, a name goes both ways — the form read is the form stored —
    /// but a run nobody reviews doesn't compose it: composed, the item is out of the system's reach. Decomposing
    /// brings one back, so that goes in any run.
    @Test func aNameWhoseSpellingsAreKeptApartIsComposedOnlyUnderReview() {
        func kept(_ name: String) -> NormalizationItem {
            NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/nfs/\(name)"), rawName: name,
                              isDirectory: false, nameKeeping: .spellingsApart)
        }
        let decomposed = kept("\(nfd).txt")
        #expect(decomposed.state == .decomposed)
        #expect(decomposed.formDecidesReach)
        #expect(!decomposed.formIsUnreadable)
        #expect(!decomposed.staysDecomposed)
        #expect(NormalizationDirection.compose.accepts(decomposed))
        #expect(!NormalizationDirection.compose.acceptsUnreviewed(decomposed))

        let composed = kept("\(nfc).txt")
        #expect(composed.state == .composed)
        #expect(composed.formDecidesReach)
        #expect(NormalizationDirection.decompose.accepts(composed))
        #expect(NormalizationDirection.decompose.acceptsUnreviewed(composed))

        // Anywhere else an unreviewed run takes what a reviewed one does.
        #expect(NormalizationDirection.compose.acceptsUnreviewed(item("/x/\(nfd).txt")))
        #expect(NormalizationDirection.decompose.acceptsUnreviewed(item("/x/\(nfc).txt")))
        #expect(!NormalizationDirection.compose.acceptsUnreviewed(item("/x/\(nfc).txt")))
        #expect(!item("/x/\(nfd).txt").formDecidesReach)
    }

    /// A name with nothing to compose is plain wherever it is.
    @Test(arguments: [NameKeeping.composed, .decomposed, .spellingsApart, .unsafeToRename])
    func aPlainNameIsPlainOnAnyVolume(_ keeping: NameKeeping) {
        let plain = NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/usb/a.txt"), rawName: "a.txt",
                                      isDirectory: false, nameKeeping: keeping)
        #expect(plain.state == .neutral)
        #expect(!plain.formIsUnreadable)
        #expect(!plain.staysDecomposed)
        #expect(!plain.formDecidesReach)
        #expect(!plain.isLeftForSafety)
    }

    /// The characters the standard forms replace for good stay as they are in an item's two names.
    @Test func anItemsNamesKeepTheCharactersTheStandardFormsReplace() {
        let raw = "\u{FA19}\(nfd).txt"
        let it = item("/x/" + raw)
        #expect(it.state == .decomposed)
        #expect(Array(it.normalizedName.unicodeScalars) == Array("\u{FA19}\(nfc).txt".unicodeScalars))
        #expect(Array(it.decomposedName.unicodeScalars) == Array(raw.unicodeScalars))
        // Alone, such a character leaves nothing to convert.
        #expect(item("/x/\u{FA19}.txt").state == .neutral)
    }

    @Test func textTakesTheDirectionsForm() {
        #expect(Array(NormalizationDirection.compose.apply(to: nfd).unicodeScalars) == Array(nfc.unicodeScalars))
        #expect(Array(NormalizationDirection.decompose.apply(to: nfc).unicodeScalars) == Array(nfd.unicodeScalars))
        #expect(NormalizationDirection.compose.apply(to: "plain") == "plain")
    }

    @Test func aCopiedNameFollowsTheOptionsButKeepsAFolderWhole() {
        let file = item("/x/\(nfd).txt")
        #expect(Array(file.copiedName(composed: true, includesExtension: true).unicodeScalars)
                == Array("\(nfc).txt".unicodeScalars))
        #expect(Array(file.copiedName(composed: false, includesExtension: true).unicodeScalars)
                == Array("\(nfd).txt".unicodeScalars))
        #expect(Array(file.copiedName(composed: true, includesExtension: false).unicodeScalars)
                == Array(nfc.unicodeScalars))

        let folder = item("/x/My.app", isDirectory: true)
        #expect(folder.copiedName(composed: true, includesExtension: false) == "My.app")
    }
}
