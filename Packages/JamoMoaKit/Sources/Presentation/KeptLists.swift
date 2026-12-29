import Domain

/// The models of the lists the app keeps whole — the two quick-options bars, the two rows of buttons, the watched
/// folders. Each shows a list it read once and keeps it whole at the next change, so a model that isn't taken over again
/// after the settings were replaced beneath the app writes its old list over the new one. Naming them all in one place
/// is what keeps one from being left out.
@MainActor
public struct KeptLists {
    public let quickOptions: QuickOptionsSelection
    public let watchedQuickOptions: QuickOptionsSelection
    public let rowActions: RowActionSelection
    public let watchedRowActions: RowActionSelection
    public let watchedFolders: WatchedFolderCoordinator

    public init(lists: ItemLists, watchedFolders: WatchedFolderCoordinator) {
        quickOptions = .manualBar(lists: lists)
        watchedQuickOptions = .watchedBar(lists: lists)
        rowActions = .manual(lists: lists)
        watchedRowActions = .watched(lists: lists)
        self.watchedFolders = watchedFolders
    }

    /// Takes every kept list over again — for settings replaced beneath the running app, by an import or a reset.
    public func reread() {
        quickOptions.reread()
        watchedQuickOptions.reread()
        rowActions.reread()
        watchedRowActions.reread()
        watchedFolders.rereadList()
    }
}
