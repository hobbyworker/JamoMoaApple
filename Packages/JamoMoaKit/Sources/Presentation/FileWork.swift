import Domain

/// Everything the app is at with files, wherever it was asked for — for the one thing the app asks of all of it.
@MainActor
public final class FileWork {
    private let endFileWork: EndFileWorkUseCase

    public init(endFileWork: EndFileWorkUseCase) {
        self.endFileWork = endFileWork
    }

    /// The app is about to quit: a rename under way is finished, and a copy or an archive that isn't whole is taken away.
    public func end() {
        endFileWork()
    }
}
