import Foundation

/// How a volume keeps the names it is handed — what a name read there says about the name stored, and which
/// conversions mean anything.
///
/// On a volume a Mac formats today a name is stored as it is written, so the name read is the name on disk, and the
/// two spellings of a name are one name. Other volumes decide the form themselves, and there the app leaves names to
/// the volume; one kind keeps the two spellings apart, and there composing a name has a price. And on some a rename
/// from one spelling to the other may cost the file, and there the app renames nothing.
public nonisolated enum NameKeeping: Sendable, Equatable {
    /// As written: the name read is the name stored, in the form it was handed. Both conversions work.
    case asWritten
    /// Composed, whatever form it is handed — and a folder's listing hands every name back decomposed. A name read
    /// there says nothing of the form stored (another system may have stored it decomposed); composing stores the
    /// name composed, and nothing can store it decomposed.
    case composed
    /// Decomposed, always: a name can't be composed there.
    case decomposed
    /// As written — and the two spellings of a name are two names, each of which can be a file of its own (an NFS
    /// share, as macOS connects one by default). Both conversions work. But the system looks a file up by its
    /// decomposed name, so a name stored composed is out of its reach: the Finder may not show the file, and neither
    /// the Finder nor most apps can open it. Composing a name there is left to a person who has been told.
    case spellingsApart
    /// The two spellings of a name find one item, on a volume where nobody knows that a rename from one to the other
    /// leaves the item there — a server's folder behind FUSE or WebDAV, a NAS behind another maker's driver. Some
    /// such volumes take the new name for another item to replace, and remove the file itself. Neither conversion is
    /// offered.
    case unsafeToRename
}
