import Foundation

/// The options of a manual conversion, kept between launches: whether a dropped folder brings its contents along, and
/// the shape a copied name takes. Each is on until the user turns it off.
public nonisolated struct ConversionOptions: Sendable {
    private let store: PreferenceStore

    public init(store: PreferenceStore) {
        self.store = store
    }

    /// A dropped folder is walked into, and its contents join the list.
    public var addsFolderContentsRecursively: Bool {
        get { store.bool(.addsFolderContentsRecursively) ?? true }
        nonmutating set { store.set(newValue, for: .addsFolderContentsRecursively) }
    }

    /// A copied name is the composed (NFC) form; off, the name as it is on disk.
    public var copiesComposedName: Bool {
        get { store.bool(.copiesComposedName) ?? true }
        nonmutating set { store.set(newValue, for: .copiesComposedName) }
    }

    /// A copied file name keeps its extension. A folder is always copied whole (``CopiedName``).
    public var copiesExtension: Bool {
        get { store.bool(.copiesExtension) ?? true }
        nonmutating set { store.set(newValue, for: .copiesExtension) }
    }
}
