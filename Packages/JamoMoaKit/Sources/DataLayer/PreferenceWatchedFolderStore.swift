import Domain
import Foundation

/// ``WatchedFolderStore`` kept among the settings: the list as JSON under ``SettingKeys/watchedFolders``.
public nonisolated struct PreferenceWatchedFolderStore: WatchedFolderStore {
    private let domain: SettingsDomain

    public init(_ domain: SettingsDomain) {
        self.domain = domain
    }

    /// Nothing under the key is an empty list. Anything there that doesn't decode as the list — another build's form, a
    /// damaged value, a value of another kind — is ``StoreFailure/unreadable``. A list where only some records don't
    /// decode is read without them: they are counted (``unreadableCount()``) and stay as they were written.
    public func load() throws(StoreFailure) -> [WatchedFolder] {
        try kept().folders
    }

    public func unreadableCount() -> Int {
        (try? kept())?.unread.count ?? 0
    }

    /// The records this build couldn't read are written back after `folders`, as they were.
    public func save(_ folders: [WatchedFolder]) {
        let unread = (try? kept())?.unread ?? []
        guard var data = try? JSONEncoder().encode(folders.map(WatchedFolderRecord.init)) else { return }
        if !unread.isEmpty {
            guard let written = (try? JSONSerialization.jsonObject(with: data)) as? [Any],
                  let whole = try? JSONSerialization.data(withJSONObject: written + unread) else { return }
            data = whole
        }
        domain.defaults.setPreferenceValue(.data(data), forKey: SettingKeys.watchedFolders)
    }

    /// What is under the key: the folders that decode, and the records that don't — each as JSON read it.
    private struct Kept {
        var folders: [WatchedFolder] = []
        var unread: [Any] = []
    }

    private func kept() throws(StoreFailure) -> Kept {
        guard let value = domain.defaults.preferenceValue(forKey: SettingKeys.watchedFolders) else { return Kept() }
        guard case .data(let data) = value else { throw .unreadable }
        if let records = try? JSONDecoder().decode([WatchedFolderRecord].self, from: data) {
            return Kept(folders: records.map(\.folder))
        }
        // Not the list as a whole: record by record, when it is a list at all.
        guard let elements = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { throw .unreadable }
        var kept = Kept()
        for element in elements {
            if let record = Self.record(element) {
                kept.folders.append(record.folder)
            } else {
                kept.unread.append(element)
            }
        }
        // None of them decodes: the list is another build's, and is left whole.
        guard !kept.folders.isEmpty else { throw .unreadable }
        return kept
    }

    private static func record(_ element: Any) -> WatchedFolderRecord? {
        guard element is [String: Any], let data = try? JSONSerialization.data(withJSONObject: element) else {
            return nil
        }
        return try? JSONDecoder().decode(WatchedFolderRecord.self, from: data)
    }
}

/// One watched folder as the list is kept — the fields and names every earlier build wrote.
nonisolated struct WatchedFolderRecord: Codable {
    let id: UUID
    let bookmarkData: Data
    let isEnabled: Bool
    let recursesIntoSubfolders: Bool
    let lastKnownPath: String

    init(_ folder: WatchedFolder) {
        id = folder.id
        bookmarkData = folder.bookmarkData
        isEnabled = folder.isEnabled
        recursesIntoSubfolders = folder.recursesIntoSubfolders
        lastKnownPath = folder.lastKnownPath
    }

    var folder: WatchedFolder {
        WatchedFolder(id: id, bookmarkData: bookmarkData, isEnabled: isEnabled,
                      recursesIntoSubfolders: recursesIntoSubfolders, lastKnownPath: lastKnownPath)
    }
}
