import Domain
import Foundation
import Observation

/// Files and folders to make one archive of.
public nonisolated struct CompressionSource: Sendable, Equatable {
    /// Each goes in whole.
    let files: [URL]
    /// The items the user handed over that ``files`` are, or are inside of — what the sandbox's access came with.
    let handedOver: [URL]

    init(files: [URL], handedOver: [URL]) {
        self.files = files
        self.handedOver = handedOver
    }

    /// The folder the first file is in — where the save panel starts.
    public var folder: URL? { files.first?.deletingLastPathComponent() }
}

/// Makes archives whose names read right on other systems, one at a time: a request waits for the user to say where the
/// archive goes, and then it is made. Requests come from the list (its rows) and from Finder (the Compress service);
/// one that lands while another is under way waits its turn.
@MainActor
@Observable
public final class FileCompression {
    public enum Phase: Sendable, Equatable {
        case idle
        /// `percent` of the files' contents have been read.
        case running(archiveName: String, percent: Int)
        /// `changedNames` are names Windows refuses, and read differently in the archive. `leftOut` are the sockets,
        /// pipes and devices that aren't in it: they have no contents.
        case finished(archiveName: String, changedNames: Int, leftOut: Int)
        /// `path` couldn't be read — `nil` when it was the archive that couldn't be written.
        case failed(archiveName: String, path: String?, reason: FailureReason)
    }

    public private(set) var phase: Phase = .idle

    private var requests: [CompressionSource] = []
    /// The user is being asked where the archive goes.
    private var isAsking = false

    /// Whether to ask the user where the next archive goes: one is requested, and nothing else is under way.
    public var isReadyToAsk: Bool {
        !requests.isEmpty && !isAsking && !isRunning
    }

    public var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    /// Whether the list's own entries — its button and its rows' menu — offer to compress: not while an archive is
    /// being made. A request from outside the window still waits its turn.
    public var offersToCompress: Bool {
        !isRunning
    }

    /// Where the developer log's lines go — set by the composition root.
    @ObservationIgnored public var developerLog: DeveloperLogWriter?

    @ObservationIgnored private let compress: CompressFilesUseCase
    @ObservationIgnored private let holdAccess: HoldAccessUseCase
    @ObservationIgnored private let revealFiles: RevealFilesUseCase
    @ObservationIgnored private var work: Task<Result<ArchiveOutcome, ArchiveFailure>, Never>?
    /// The archive last made.
    @ObservationIgnored private var archive: URL?

    public init(compress: CompressFilesUseCase, holdAccess: HoldAccessUseCase, revealFiles: RevealFilesUseCase) {
        self.compress = compress
        self.holdAccess = holdAccess
        self.revealFiles = revealFiles
    }

    /// Files another app handed over (the Finder service).
    public func request(_ files: [URL]) {
        request(CompressionSource(files: files, handedOver: files))
    }

    public func request(_ source: CompressionSource) {
        guard !source.files.isEmpty else { return }
        requests.append(source)
    }

    /// Takes the next request to ask about. Whoever takes it answers with ``answer(_:for:)``; until then no other is
    /// handed out.
    public func nextToAsk() -> CompressionSource? {
        guard isReadyToAsk else { return nil }
        isAsking = true
        return requests.removeFirst()
    }

    /// The filename extension the archives take, without the dot — the kind of file the user is asked a place for.
    public var archiveExtension: String { compress.archiveExtension }

    /// The name to suggest for the archive. `several` names one of more than one item.
    public func suggestedName(for source: CompressionSource, several: String) -> String {
        compress.suggestedName(for: source.files, several: several)
    }

    /// Where the user wants the archive of `source` — `nil` when they'd rather not have it. Replaces what is there.
    public func answer(_ destination: URL?, for source: CompressionSource) {
        isAsking = false
        guard let destination else { return }
        // The panel's URL spells the name decomposed; the archive's own is composed, like the names in it. Told as Finder
        // shows it.
        let name = ShownName.of(NameForm.composed(destination.lastPathComponent))
        phase = .running(archiveName: name, percent: 0)
        let compress = self.compress
        // Its own hold: the list lets go of its access when it is emptied, which may be before this is done.
        let access = holdAccess(source.handedOver)
        let onProgress: @Sendable (Double) -> Void = { [weak self] share in
            Task { @MainActor [weak self] in self?.advance(to: share) }
        }
        let making = Task.detached(priority: .userInitiated) { () -> Result<ArchiveOutcome, ArchiveFailure> in
            defer { access.end() }
            do throws(ArchiveFailure) {
                return .success(try compress(source.files, to: destination, onProgress: onProgress))
            } catch {
                return .failure(error)
            }
        }
        work = making
        Task { [self] in finish(await making.value, name: name, at: destination) }
    }

    /// Stops making the archive. Nothing is left of it.
    public func stop() {
        work?.cancel()
    }

    /// The user has seen how it ended.
    public func dismiss() {
        guard !isRunning else { return }
        phase = .idle
    }

    /// Shows the archive last made in Finder.
    public func revealArchive() {
        guard let archive else { return }
        revealFiles([archive])
    }

    private func advance(to share: Double) {
        // One can still be in flight after the archive is done.
        guard case .running(let name, let percent) = phase else { return }
        phase = .running(archiveName: name, percent: max(percent, Int(share * 100)))
    }

    private func finish(_ result: Result<ArchiveOutcome, ArchiveFailure>, name: String, at destination: URL) {
        work = nil
        switch result {
        case .success(let outcome):
            archive = destination
            phase = .finished(archiveName: name, changedNames: outcome.changedNames, leftOut: outcome.leftOut)
            developerLog? { [.compressed(path: destination.path)] }
        case .failure(.cancelled):
            phase = .idle
        case .failure(.unreadable(let path, let failure)):
            fail(name: name, path: path, failure, loggedAs: path)
        case .failure(.unwritable(let failure)):
            fail(name: name, path: nil, failure, loggedAs: destination.path)
        }
    }

    private func fail(name: String, path: String?, _ failure: FileFailure, loggedAs loggedPath: String) {
        let reason = FailureReason(failure)
        phase = .failed(archiveName: name, path: path, reason: reason)
        developerLog? { [.compressFailed(path: loggedPath, reason: reason)] }
    }
}
