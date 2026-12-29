import Darwin
import Foundation
import os

/// The files and folders being written that aren't whole yet. Each is taken away when what writes it doesn't come to its
/// end — and a quit takes away the ones under way: half a file under a whole one's name looks like the whole one.
nonisolated final class UnfinishedItems: Sendable {
    private struct State {
        var items: [URL] = []
        var hasEnded = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Whether what is under way is to stop.
    var hasEnded: Bool { state.withLock(\.hasEnded) }

    /// Notes that `item` is being written. `false` when nothing is to begin any more.
    func begin(_ item: URL) -> Bool {
        state.withLock { state in
            if !state.hasEnded { state.items.append(item) }
            return !state.hasEnded
        }
    }

    /// `item` is whole, or gone.
    func finish(_ item: URL) {
        state.withLock { state in
            if let index = state.items.firstIndex(of: item) { state.items.remove(at: index) }
        }
    }

    /// Lets nothing begin any more, and takes away what is under way. What writes an item takes it away itself as it
    /// stops, and is waited for — a network volume keeps a file that is still open, and the folder it is in. An item
    /// still there after `patience` seconds goes all the same.
    func end(patience: TimeInterval = 3) {
        state.withLock { $0.hasEnded = true }
        let step: TimeInterval = 0.02
        var waited: TimeInterval = 0
        while waited < patience, state.withLock({ !$0.items.isEmpty }) {
            Thread.sleep(forTimeInterval: step)
            waited += step
        }
        state.withLock(\.items).forEach { Self.remove($0) }
    }

    /// Takes `item` away with everything in it. What the copy of a locked or a protected item took over from it can keep
    /// it from going, and is taken off. So can what is still being written into a folder, and a server that goes on
    /// listing for a moment what it has already dropped: it is tried a few times, further and further apart.
    ///
    /// `made` is what was written, by the paths the system was handed, a folder before what is in it. It goes first, one
    /// by one, since a folder can't always be emptied by what it lists:
    ///
    /// - macOS 27 removes an item from an exFAT disk only under the spelling it was made with, and lists it decomposed.
    /// - On a volume without extended attributes the system keeps them in a `._name` file next to `name`, which a
    ///   sandboxed app may not remove: it goes with `name` itself.
    static func remove(_ item: URL, made: [String] = []) {
        made.forEach(unprotect)
        for path in made.reversed() { Darwin.remove(path) }
        for pause in [0, 0.1, 0.2, 0.4, 0.8] {
            Thread.sleep(forTimeInterval: pause)
            guard (try? FileManager.default.removeItem(at: item)) == nil, exists(item) else { return }
            unprotect(item.path)
            var inside: [String] = []
            for case let name as String in FileManager.default.enumerator(atPath: item.path)
                ?? FileManager.DirectoryEnumerator() {
                inside.append(item.path + "/" + name)
                unprotect(item.path + "/" + name)
            }
            for path in inside.reversed() { Darwin.remove(path) }
        }
    }

    /// Takes off what keeps an item, or what is in it, from being removed: the lock, the access list, and a folder's
    /// being read-only.
    private static func unprotect(_ path: String) {
        lchflags(path, 0)
        if let nobody = acl_init(1) {
            acl_set_link_np(path, ACL_TYPE_EXTENDED, nobody)
            acl_free(UnsafeMutableRawPointer(nobody))
        }
        var info = stat()
        if lstat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { chmod(path, S_IRWXU) }
    }

    static func exists(_ item: URL) -> Bool {
        var info = stat()
        return item.withUnsafeFileSystemRepresentation { path in path.map { lstat($0, &info) == 0 } ?? false }
    }
}
