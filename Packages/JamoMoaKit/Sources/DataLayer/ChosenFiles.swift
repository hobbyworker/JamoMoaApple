import Domain
import Foundation

/// ``UserFiles`` for files the user picked in a panel — the panel's grant is what lets the app write or read them.
public nonisolated struct ChosenFiles: UserFiles {
    public init() {}

    public func write(_ data: Data, to url: URL) throws(FileFailure) {
        try WrittenFile.write(data, to: url)
    }

    public func read(from url: URL) throws(FileFailure) -> Data {
        do {
            return try Data(contentsOf: url)
        } catch {
            throw FileFailure(systemError: error)
        }
    }
}
