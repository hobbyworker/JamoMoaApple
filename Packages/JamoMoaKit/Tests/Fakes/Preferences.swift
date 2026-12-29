import Domain
import Foundation

/// ``PreferenceStore`` in memory.
public nonisolated final class InMemoryPreferenceStore: PreferenceStore, @unchecked Sendable {
    // `@unchecked Sendable`: state is only touched under `lock`.
    private let lock = NSLock()
    private var switches: [Setting: Bool]
    private var lists: [ItemList: [String]]
    /// Lists kept in a form this build can't read — another build's, or a damaged value.
    private var unreadableLists: Set<ItemList> = []
    private var language: LanguageChoice?

    public init(_ switches: [Setting: Bool] = [:], lists: [ItemList: [String]] = [:], language: LanguageChoice? = nil) {
        self.switches = switches
        self.lists = lists
        self.language = language
    }

    public func bool(_ setting: Setting) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return switches[setting]
    }

    public func set(_ value: Bool, for setting: Setting) {
        lock.lock()
        defer { lock.unlock() }
        switches[setting] = value
    }

    public func ids(_ list: ItemList) throws(StoreFailure) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        if unreadableLists.contains(list) { throw .unreadable }
        return lists[list]
    }

    public func set(_ ids: [String], for list: ItemList) {
        lock.lock()
        defer { lock.unlock() }
        lists[list] = ids
        unreadableLists.remove(list)
    }

    /// Keeps `list` in a form this build can't read, in place of any ids.
    public func holdUnreadable(_ list: ItemList) {
        lock.lock()
        defer { lock.unlock() }
        lists[list] = nil
        unreadableLists.insert(list)
    }

    /// Whether `list` is still kept in the form this build can't read — nothing was written over it.
    public func holdsUnreadable(_ list: ItemList) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return unreadableLists.contains(list)
    }

    /// The ids kept for `list` as they are — `nil` when none (never kept, or unreadable). For a test's assertions.
    public func kept(_ list: ItemList) -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        return lists[list]
    }

    public func languageChoice() -> LanguageChoice? {
        lock.lock()
        defer { lock.unlock() }
        return language
    }

    public func setLanguageChoice(_ choice: LanguageChoice) {
        lock.lock()
        defer { lock.unlock() }
        language = choice
    }
}

/// ``SettingsArchive`` in memory: a settings file is the stored data itself, and anything else isn't one.
public nonisolated final class InMemorySettingsArchive: SettingsArchive, @unchecked Sendable {
    // `@unchecked Sendable`: state is only touched under `lock`.
    private let lock = NSLock()
    private var settings: Data?
    private var removals = 0

    /// - Parameter settings: what is stored; `nil` when nothing portable is.
    public init(_ settings: Data? = nil) {
        self.settings = settings
    }

    public var stored: Data? {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public var removeAllCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return removals
    }

    /// The modes each import that was a settings file came in with, in order.
    public var importModes: [SettingsImportMode] {
        lock.lock()
        defer { lock.unlock() }
        return modes
    }

    private var modes: [SettingsImportMode] = []

    public var hasPortableSettings: Bool { stored != nil }

    public var fileExtension: String { "settings" }

    public func exportData() throws(FileFailure) -> Data {
        guard let stored else { throw .fake(.fileReadNoSuchFile) }
        return Data("settings:".utf8) + stored
    }

    /// Either mode takes the file whole — the fake keeps one blob — and records which one came.
    public func importData(_ data: Data, mode: SettingsImportMode) throws(SettingsTransferError) {
        let prefix = Data("settings:".utf8)
        guard data.starts(with: prefix) else { throw .notASettingsFile }
        lock.lock()
        defer { lock.unlock() }
        settings = data.dropFirst(prefix.count)
        modes.append(mode)
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        settings = nil
        removals += 1
    }
}

/// ``WatchedFolderStore`` in memory, counting saves.
public nonisolated final class InMemoryWatchedFolderStore: WatchedFolderStore, @unchecked Sendable {
    // `@unchecked Sendable`: state is only touched under `lock`.
    private let lock = NSLock()
    private var folders: [WatchedFolder]
    private var saves = 0
    /// What is kept is a list this build can't read — one another build wrote in a form this one doesn't know.
    private var unreadable = false
    /// Folders kept beside the list's, in a form this build can't read.
    private var unreadableFolders = 0

    public init(_ folders: [WatchedFolder] = []) {
        self.folders = folders
    }

    public var saveCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return saves
    }

    /// A store that keeps a list this build can't read.
    public static func unreadable() -> InMemoryWatchedFolderStore {
        let store = InMemoryWatchedFolderStore()
        store.holdUnreadableList()
        return store
    }

    /// Keeps a list this build can't read, in place of any folders.
    public func holdUnreadableList() {
        lock.lock()
        defer { lock.unlock() }
        folders = []
        unreadable = true
    }

    /// Whether the unreadable list is still what is kept — nothing was written over it.
    public var holdsUnreadableList: Bool {
        lock.lock()
        defer { lock.unlock() }
        return unreadable
    }

    public func load() throws(StoreFailure) -> [WatchedFolder] {
        lock.lock()
        defer { lock.unlock() }
        if unreadable { throw .unreadable }
        return folders
    }

    public func save(_ folders: [WatchedFolder]) {
        lock.lock()
        defer { lock.unlock() }
        self.folders = folders
        unreadable = false
        saves += 1
    }

    /// Keeps `count` folders this build can't read beside the ones it can.
    public func holdUnreadableFolders(_ count: Int) {
        lock.lock()
        defer { lock.unlock() }
        unreadableFolders = count
    }

    public func unreadableCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return unreadable ? 0 : unreadableFolders
    }
}

/// ``UserFiles`` in memory, keyed by path.
public nonisolated final class InMemoryUserFiles: UserFiles, @unchecked Sendable {
    // `@unchecked Sendable`: `files` is only touched under `lock`.
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    /// Every write fails, the way a folder without write permission refuses one. Set before the fake is handed over.
    public var failsWriting = false

    public init() {}

    public func write(_ data: Data, to url: URL) throws(FileFailure) {
        if failsWriting { throw .fake(.fileWriteNoPermission) }
        lock.lock()
        defer { lock.unlock() }
        files[url.path] = data
    }

    public func read(from url: URL) throws(FileFailure) -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let data = files[url.path] else { throw .fake(.fileReadNoSuchFile) }
        return data
    }
}
