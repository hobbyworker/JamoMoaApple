import Domain
import Foundation

/// Why something failed, as the screens get it: the cause, which they word — or, where the app doesn't know it, what
/// the system said.
public nonisolated struct FailureReason: Sendable, Equatable {
    /// What stood in the way — the Domain's ``FileFailure/Cause``, case for case.
    public enum Cause: Sendable, Equatable, CaseIterable {
        case nameIsTaken, mayLoseItem, nameOutOfReach, losesDownloadMark, losesForkOrAttribute, losesLink,
             goesIntoItself, hasNoContents, notAllowed, volumeIsReadOnly, notFound, noSpace, nameTooLong, tooLarge, inUse, unreachable,
             deviceError
    }

    public let cause: Cause?
    /// The system's own words for the failure — shown as the system's, never read here.
    public let systemText: String
    private let failure: FileFailure

    init(_ failure: FileFailure) {
        self.failure = failure
        systemText = failure.systemText
        cause = failure.cause.map { cause in
            switch cause {
            case .nameIsTaken:       .nameIsTaken
            case .mayLoseItem:       .mayLoseItem
            case .nameOutOfReach:    .nameOutOfReach
            case .losesDownloadMark: .losesDownloadMark
            case .losesForkOrAttribute: .losesForkOrAttribute
            case .losesLink:         .losesLink
            case .goesIntoItself:    .goesIntoItself
            case .hasNoContents:     .hasNoContents
            case .notAllowed:        .notAllowed
            case .volumeIsReadOnly:  .volumeIsReadOnly
            case .notFound:          .notFound
            case .noSpace:           .noSpace
            case .nameTooLong:       .nameTooLong
            case .tooLarge:          .tooLarge
            case .inUse:             .inUse
            case .unreachable:       .unreachable
            case .deviceError:       .deviceError
            }
        }
    }

    /// The same reason: the Domain's own sameness — the same error domain, code and cause.
    public static func == (lhs: FailureReason, rhs: FailureReason) -> Bool {
        lhs.failure == rhs.failure
    }
}

/// What a screen tells of a name whose volume keeps names another way than a Mac's own disk does, or may — the
/// Domain's ``NameKeeping`` for such a volume, case for case. The screen tells why once; where the volume decides
/// the form (``replacesFormRead``), the row says it in place of the form read.
public nonisolated enum KeptForm: Sendable, Hashable {
    /// Stored composed, read decomposed (FAT, exFAT, UDF, an SMB share): the form read says nothing of the form
    /// stored. Composing stores the name composed again.
    case storedComposed
    /// Stored decomposed, always (Mac OS Extended): the name can't be composed there.
    case storedDecomposed
    /// Stored as written, the two spellings two names (an NFS share): an item with a composed name doesn't open on
    /// this Mac, one with a decomposed name does. The form read is the form stored.
    case spellingsApart
    /// The two spellings find one item, on a volume where changing one for the other might cost the item: names there
    /// are left as they are.
    case unsafeToRename

    /// Whether the form read says nothing of the name — the volume decides it — so the row says this instead.
    public var replacesFormRead: Bool {
        switch self {
        case .storedComposed, .storedDecomposed, .unsafeToRename: true
        case .spellingsApart:                                     false
        }
    }
}

/// One row of a list the screens draw — what a ``NormalizationItem`` shows. The screens see this and never the
/// Domain's item, so a change to the item's rules reaches them only through here.
public nonisolated struct ItemRow: Identifiable, Sendable, Equatable {
    /// The item's form on disk — the Domain's ``NormalizationItem/State``, case for case.
    public enum State: Sendable, Equatable {
        /// Holds decomposed (NFD) bytes — Compose applies.
        case decomposed
        /// Already composed (NFC), but has a decomposed form — Decompose applies.
        case composed
        /// Nothing to do in either direction (ASCII, or a name with no decomposition).
        case neutral
    }

    public let id: UUID
    public let url: URL
    let normalizedName: String
    let decomposedName: String
    public let isDirectory: Bool
    public let state: State
    /// What there is to tell of the row's volume: what the row says in place of "decomposed" when the volume decides
    /// the name's form, or that the name's form decides whether the item opens on this Mac — `nil` on a volume that
    /// keeps names as a Mac's own disk does, and for a name with nothing to compose.
    public let keptForm: KeptForm?
    /// Why the last rename failed — `nil` when it didn't.
    public let failure: FailureReason?
    /// The name as it is on disk right now — the Domain's own rule, carried over.
    let currentName: String
    /// ``currentName`` as Finder shows it.
    public let shownName: String
    /// The conversion this row offers — the Domain's eligibility rule for its form: compose for a decomposed name,
    /// decompose for a composed one, none when there is nothing to do — or when the volume can't store the name
    /// that way. A failed rename keeps the form, so the row offers the same conversion again.
    public let offeredConversion: ConversionDirection?

    init(_ item: NormalizationItem) {
        id = item.id
        url = item.url
        normalizedName = item.normalizedName
        decomposedName = item.decomposedName
        isDirectory = item.isDirectory
        state = switch item.state {
        case .decomposed: .decomposed
        case .composed: .composed
        case .neutral: .neutral
        }
        keptForm = if item.staysDecomposed {
            .storedDecomposed
        } else if item.formIsUnreadable {
            .storedComposed
        } else if item.formDecidesReach {
            .spellingsApart
        } else if item.isLeftForSafety {
            .unsafeToRename
        } else {
            nil
        }
        failure = item.failure.map(FailureReason.init)
        currentName = item.currentName
        shownName = ShownName.of(item.currentName)
        offeredConversion = if NormalizationDirection.compose.accepts(item) {
            .compose
        } else if NormalizationDirection.decompose.accepts(item) {
            .decompose
        } else {
            nil
        }
    }

    /// The folder the item is in, as a path — what the path column shows and sorts by.
    public var folderPath: String {
        url.deletingLastPathComponent().path
    }

    /// The name taken apart, as Finder would show it — `nil` when it holds no mark worth showing.
    public var decomposition: NameDecomposition.Result? {
        NameDecomposition.of(ShownName.of(decomposedName))
    }

    /// The text a name copy of this row puts on the clipboard — the Domain's ``CopiedName``.
    func copiedName(composed: Bool, includesExtension: Bool) -> String {
        CopiedName.text(normalizedName: normalizedName, currentName: currentName, isDirectory: isDirectory,
                        composed: composed, includesExtension: includesExtension)
    }
}

public extension Sequence where Element == ItemRow {
    /// Whether any of these rows offers `direction` — what a selection's Compose or Decompose would act on.
    func offer(_ direction: ConversionDirection) -> Bool {
        contains { $0.offeredConversion == direction }
    }
}

/// An entry the walk couldn't read (a folder without permission, a file that vanished) — kept and reported, never
/// dropped.
public nonisolated struct ScanProblem: Identifiable, Sendable, Equatable {
    /// Where it is — `nil` when that can't be told. An item dropped and gone before it was read arrives as a reference
    /// that leads nowhere: it has no path to name.
    public let path: String?
    public let failure: FailureReason
    /// Its place among the list's problems: two without a path are still two.
    public let id: Int

    init(_ failure: ScanFailure, at index: Int) {
        path = failure.path.isEmpty ? nil : failure.path
        self.failure = FailureReason(failure.failure)
        id = index
    }
}

/// A plan as the screens draw it: its rows, what couldn't be read, and the counts the buttons need.
public nonisolated struct ReviewList: Sendable, Equatable {
    public let items: [ItemRow]
    public let scanFailures: [ScanProblem]
    public let composableCount: Int
    let decomposableCount: Int
    public let failedCount: Int
    public let hasComposable: Bool
    public let hasDecomposable: Bool
    /// What the rows say of their volumes (``ItemRow/keptForm``) — the screen tells why once for each, for the list.
    public let keptForms: Set<KeptForm>
    var isEmpty: Bool { items.isEmpty }

    init(_ plan: NormalizationPlan) {
        items = plan.items.map(ItemRow.init)
        scanFailures = plan.scanFailures.enumerated().map { ScanProblem($0.element, at: $0.offset) }
        composableCount = plan.composableCount
        decomposableCount = plan.decomposableCount
        failedCount = plan.failedCount
        hasComposable = plan.hasComposable
        hasDecomposable = plan.hasDecomposable
        keptForms = Set(items.compactMap(\.keptForm))
    }

    private init(_ list: ReviewList, items: [ItemRow]) {
        self.items = items
        scanFailures = list.scanFailures
        composableCount = list.composableCount
        decomposableCount = list.decomposableCount
        failedCount = list.failedCount
        hasComposable = list.hasComposable
        hasDecomposable = list.hasDecomposable
        keptForms = list.keptForms
    }

    /// The same list with its rows in path order — a watched folder's contents read top to bottom like the folder.
    func sortedByPath() -> ReviewList {
        ReviewList(self, items: items.sorted { $0.url.path < $1.url.path })
    }
}
