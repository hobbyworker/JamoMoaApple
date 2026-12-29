import Foundation

/// One line of the developer log. What is kept is the time and the message; a row's identity on screen is the log
/// window's (``DeveloperLogRow`` in Presentation).
public nonisolated struct DeveloperLogEntry: Sendable, Equatable {
    public let timestamp: Date
    public let message: String

    public init(timestamp: Date, message: String) {
        self.timestamp = timestamp
        self.message = message
    }
}
