import Foundation

/// A single file or folder under consideration, with both canonical forms of its
/// name (composed NFC / decomposed NFD) and which form it's currently in on disk.
///
/// Conversion is **bidirectional**: a decomposed name can be composed to NFC, and
/// a composed name can be decomposed back to NFD — `state` says which form is on
/// disk right now, and therefore which way it can go next.
public nonisolated struct NormalizationItem: Identifiable, Sendable, Equatable {
    public let id: UUID
    /// Where the item is — its folder is where a rename happens. An item the
    /// system handed over comes with the system's spelling of its name, which
    /// may be NFD whatever the name on disk, so the leaf never names the entry
    /// to rename; ``rawName`` does. Everything listed under it carries its exact
    /// name (``Foundation/URL/entry(named:isDirectory:)``).
    ///
    /// Mutable because converting a parent directory moves its children: their
    /// URLs are then rebased under the parent's new path so the plan stays valid
    /// no matter what order items are converted in.
    public var url: URL
    /// The exact name on disk — byte-preserving, NFD, NFC or a mix: as first
    /// listed, then as the last rename wrote it.
    var rawName: String
    /// `rawName` composed (``NameForm/composed(_:)``) — constant for the item's lifetime.
    public let normalizedName: String
    /// `rawName` decomposed (``NameForm/decomposed(_:)``) — constant for the item's lifetime.
    public let decomposedName: String
    public let isDirectory: Bool
    /// Which canonical form is on disk right now.
    public var state: State
    /// How the item's volume keeps names (``RawEntry/nameKeeping``) — known from the volume, or found out when a
    /// rename left the name reading as it did (``NameKeeping/unsafeToRename``). Where the volume decides the form, a name
    /// reads the volume's way whatever is stored, so ``state`` says how the name reads without saying what is on
    /// disk.
    public internal(set) var nameKeeping: NameKeeping
    /// Why the most recent rename failed, or `nil` if the last operation
    /// succeeded / none has run. Decoupled from ``state`` so a failure doesn't
    /// lose track of the form the file is actually in (a failed rename leaves
    /// the file untouched, so the form — and the action offered — is unchanged;
    /// only this badge is added).
    public var failure: FileFailure?

    public enum State: Sendable, Equatable {
        /// On disk in NFD (decomposed) form — this is what the app exists to fix.
        /// Can be **composed** to NFC.
        case decomposed
        /// On disk in NFC (composed) form *and* has composable content. Can be
        /// **decomposed** back to NFD.
        case composed
        /// Nothing to compose or decompose (e.g. pure ASCII): both canonical
        /// forms are identical, so neither direction does anything.
        case neutral
    }

    /// The name currently on disk, implied by ``state``. (For `.neutral` the two
    /// forms are equal, so either works.)
    public var currentName: String {
        switch state {
        case .decomposed:        decomposedName
        case .composed, .neutral: normalizedName
        }
    }

    /// The text a name copy puts on the clipboard — see ``CopiedName``.
    func copiedName(composed: Bool, includesExtension: Bool) -> String {
        CopiedName.text(normalizedName: normalizedName, currentName: currentName, isDirectory: isDirectory,
                        composed: composed, includesExtension: includesExtension)
    }

    public init(id: UUID, url: URL, rawName: String, isDirectory: Bool, nameKeeping: NameKeeping = .asWritten) {
        self.id = id
        self.url = url
        self.rawName = rawName
        self.normalizedName = NameForm.composed(rawName)
        self.decomposedName = NameForm.decomposed(rawName)
        self.isDirectory = isDirectory
        self.nameKeeping = nameKeeping
        self.failure = nil

        // Compare by raw scalars throughout: `String ==` uses canonical
        // equivalence and would call an NFD name equal to its NFC form, hiding
        // exactly the distinction we need.
        if normalizedName.unicodeScalars.elementsEqual(decomposedName.unicodeScalars) {
            // The two canonical forms coincide → nothing composable (ASCII, etc.).
            self.state = .neutral
        } else if !rawName.unicodeScalars.elementsEqual(normalizedName.unicodeScalars) {
            // Not already NFC → it's decomposed (or mixed), so it can be composed.
            self.state = .decomposed
        } else {
            // Already NFC, with composable content → it can be decomposed.
            self.state = .composed
        }
    }

    /// Whether the name's form on disk can't be read: it reads decomposed because its volume hands every name back
    /// that way, while storing it composed.
    public var formIsUnreadable: Bool {
        nameKeeping == .composed && state == .decomposed
    }

    /// Whether the name stays decomposed whatever is done: its volume stores every name that way.
    public var staysDecomposed: Bool {
        nameKeeping == .decomposed && state == .decomposed
    }

    /// Whether the name's form decides if the system finds the item: its volume keeps the two spellings of a name
    /// apart, and this name has two. Composed, it is out of the system's reach; decomposed, in it.
    public var formDecidesReach: Bool {
        nameKeeping == .spellingsApart && state != .neutral
    }

    /// Whether the name stays decomposed because a rename might cost the file (``NameKeeping/unsafeToRename``).
    public var isLeftForSafety: Bool {
        nameKeeping == .unsafeToRename && state == .decomposed
    }
}
