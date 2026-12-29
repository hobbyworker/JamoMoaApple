import Domain
import Foundation
@testable import Presentation
import Testing

/// What a row offers is the Domain's eligibility rule, carried to the screens as a value.
struct ItemRowTests {
    private func row(_ name: String) -> ItemRow {
        ItemRow(NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/tmp").appendingPathComponent(name), rawName: name,
                                  isDirectory: false))
    }

    @Test func eachFormOffersTheConversionTheDomainAccepts() {
        let decomposed = row("\u{1112}\u{1161}\u{11AB}.txt")    // NFD
        let composed = row("\u{D55C}.txt")                      // NFC
        let neutral = row("plain.txt")

        #expect(decomposed.offeredConversion == .compose)
        #expect(composed.offeredConversion == .decompose)
        #expect(neutral.offeredConversion == nil)
    }

    /// What Finder shows as `비율 16/9.txt` is `비율 16:9.txt` on disk: the row reads as Finder does, in both forms, and
    /// taken apart. The name it copies and the path it stands for stay the disk's.
    @Test func aRowReadsAsFinderShowsTheName() {
        let composed = row("비율 16:9.txt")
        #expect(composed.shownName == "비율 16/9.txt")

        let decomposed = row("비율 16:9.txt".decomposedStringWithCanonicalMapping)
        #expect(decomposed.shownName.unicodeScalars
            .elementsEqual("비율 16/9.txt".decomposedStringWithCanonicalMapping.unicodeScalars))
        #expect(decomposed.decomposition?.spelledOut == "ㅂㅣㅇㅠㄹ 16/9.txt")
        #expect(decomposed.decomposition?.count == 5)

        for row in [composed, decomposed] {
            #expect(row.copiedName(composed: true, includesExtension: true) == "비율 16:9.txt")
            #expect(row.url.lastPathComponent == "비율 16:9.txt")
        }
    }

    private func item(on keeping: NameKeeping) -> NormalizationItem {
        NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/usb/\u{1112}\u{1161}\u{11AB}.txt"),
                          rawName: "\u{1112}\u{1161}\u{11AB}.txt", isDirectory: false, nameKeeping: keeping)
    }

    /// A name whose volume stores names composed says so in place of its form and offers Compose — and, once
    /// composed, offers nothing: there a name can't be taken apart.
    @Test func aNameItsVolumeStoresComposedOffersComposeOnly() {
        var item = item(on: .composed)
        let unread = ItemRow(item)
        #expect(unread.keptForm == .storedComposed)
        #expect(unread.offeredConversion == .compose)
        #expect(ReviewList(NormalizationPlan(items: [item])).keptForms == [.storedComposed])

        item.state = .composed
        let composed = ItemRow(item)
        #expect(composed.keptForm == nil)
        #expect(composed.offeredConversion == nil)
        #expect(ReviewList(NormalizationPlan(items: [item])).keptForms.isEmpty)
    }

    /// A name whose volume stores names decomposed says so and offers nothing.
    @Test func theOtherVolumesSayTheirOwn() {
        let decomposed = ItemRow(item(on: .decomposed))
        #expect(decomposed.keptForm == .storedDecomposed)
        #expect(decomposed.offeredConversion == nil)

        let list = ReviewList(NormalizationPlan(items: [item(on: .decomposed), item(on: .composed), item(on: .asWritten)]))
        #expect(list.keptForms == [.storedDecomposed, .storedComposed])
        #expect(list.composableCount == 2)
    }

    /// Where the two spellings of a name are two names, a row says its form as read — it is the form stored — and
    /// offers both conversions; that its form decides whether the file opens here is for the screen to tell, once.
    @Test func aNameWhoseSpellingsAreKeptApartSaysItsFormAndThatItMatters() {
        var item = item(on: .spellingsApart)
        let decomposed = ItemRow(item)
        #expect(decomposed.state == .decomposed)
        #expect(decomposed.keptForm == .spellingsApart)
        #expect(decomposed.offeredConversion == .compose)

        item.state = .composed
        let composed = ItemRow(item)
        #expect(composed.keptForm == .spellingsApart)
        #expect(composed.offeredConversion == .decompose)
        #expect(ReviewList(NormalizationPlan(items: [item])).keptForms == [.spellingsApart])

        #expect(!KeptForm.spellingsApart.replacesFormRead)
        for form in [KeptForm.storedComposed, .storedDecomposed, .unsafeToRename] {
            #expect(form.replacesFormRead)
        }
    }

    /// Where a rename might cost the file a decomposed name says so in place of its form and offers nothing; a composed
    /// one has nothing to say, and offers nothing either.
    @Test func aNameWhoseRenameMightCostTheFileSaysSoAndOffersNothing() {
        var item = item(on: .unsafeToRename)
        let left = ItemRow(item)
        #expect(left.keptForm == .unsafeToRename)
        #expect(left.offeredConversion == nil)
        #expect(ReviewList(NormalizationPlan(items: [item])).keptForms == [.unsafeToRename])

        item.state = .composed
        #expect(ItemRow(item).keptForm == nil)
        #expect(ItemRow(item).offeredConversion == nil)
        let plain = NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/fuse/a.txt"), rawName: "a.txt",
                                      isDirectory: false, nameKeeping: .unsafeToRename)
        #expect(ItemRow(plain).keptForm == nil)
    }

    /// On a volume that stores a name as written a row says its form, and a plain name says nothing anywhere.
    @Test func anOrdinaryRowSaysNothingOfItsVolume() {
        #expect(row("\u{1112}\u{1161}\u{11AB}.txt").keptForm == nil)
        let plain = NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/usb/a.txt"), rawName: "a.txt",
                                      isDirectory: false, nameKeeping: .decomposed)
        #expect(ItemRow(plain).keptForm == nil)
        let plainApart = NormalizationItem(id: UUID(), url: URL(fileURLWithPath: "/nfs/a.txt"), rawName: "a.txt",
                                           isDirectory: false, nameKeeping: .spellingsApart)
        #expect(ItemRow(plainApart).keptForm == nil)
    }

    /// Every cause reaches the screens as itself, apart from the system's words — and a failure the app knows the cause
    /// of isn't the same as one of that code it doesn't.
    @Test(arguments: zip(FileFailure.Cause.allCases, FailureReason.Cause.allCases))
    func aCauseReachesTheScreens(cause: FileFailure.Cause, told: FailureReason.Cause) {
        let known = FailureReason(FileFailure(domain: NSPOSIXErrorDomain, code: 45,
                                              systemText: "Operation not supported", cause: cause))
        let unknown = FailureReason(FileFailure(domain: NSPOSIXErrorDomain, code: 45,
                                                systemText: "Operation not supported"))
        #expect(String(describing: cause) == String(describing: told))
        #expect(known.cause == told)
        #expect(unknown.cause == nil && unknown.systemText == "Operation not supported")
        #expect(known != unknown)
    }

    @Test func aSelectionOffersWhatAnyOfItsRowsOffers() {
        let rows = [row("plain.txt"), row("\u{1112}\u{1161}\u{11AB}.txt")]

        #expect(rows.offer(.compose))
        #expect(!rows.offer(.decompose))
        #expect(![row("plain.txt")].offer(.compose))
        #expect(![ItemRow]().offer(.compose))
    }
}
