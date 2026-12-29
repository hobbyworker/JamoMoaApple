import Darwin
@testable import DataLayer
import Domain
import Foundation
import Testing

/// Items a rename could go wrong for on a real disk: links, the longest names, folders deeper than a path is long.
struct HardNamesTests {
    private let repository = FileSystemRepository()

    private func plan(_ urls: [URL]) -> NormalizationPlan {
        BuildNormalizationPlanUseCase(fileSystem: repository, newID: { UUID() })(urls)
    }

    private func convert(_ plan: NormalizationPlan, _ direction: NormalizationDirection) -> NormalizationPlan {
        NormalizePlanUseCase(fileSystem: repository)(plan, direction: direction)
    }

    private func nfd(_ name: String) -> String { name.decomposedStringWithCanonicalMapping }
    private func nfc(_ name: String) -> String { name.precomposedStringWithCanonicalMapping }

    /// The names in a folder, scalar for scalar.
    private func names(in folder: URL) throws -> Set<[Unicode.Scalar]> {
        Set(try repository.rawEntries(inDirectory: folder).map { Array($0.rawName.unicodeScalars) })
    }

    private func create(_ path: String) {
        let descriptor = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
        #expect(descriptor >= 0)
        close(descriptor)
    }

    // MARK: - Links

    /// A link's own name changes; where it leads doesn't, and what it leads to isn't walked into — not even up.
    @Test func aSymbolicLinkIsRenamedAsItself() throws {
        let folder = try TemporaryFolder()
        let base = folder.url.path + "/"
        create(base + nfd("원본.txt"))
        #expect(mkdir(base + nfd("폴더"), 0o755) == 0)
        #expect(symlink(nfd("원본.txt"), base + nfd("링크.txt")) == 0)
        #expect(symlink(nfd("없는 것"), base + nfd("끊긴 링크")) == 0)
        #expect(symlink("..", base + nfd("폴더") + "/" + nfd("위로")) == 0)

        let result = convert(plan([folder.url]), .compose)

        #expect(result.items.allSatisfy { $0.failure == nil && $0.state != .decomposed })
        #expect(result.items.count == 6)
        #expect(result.scanFailures.isEmpty)
        #expect(try names(in: folder.url)
            == Set(["원본.txt", "폴더", "링크.txt", "끊긴 링크"].map { Array(nfc($0).unicodeScalars) }))
        var target = [CChar](repeating: 0, count: 1024)
        let count = readlink(base + nfc("링크.txt"), &target, target.count)
        #expect(Array(target[..<count]).map(UInt8.init(bitPattern:)) == Array(nfd("원본.txt").utf8))
        #expect(access(base + nfc("링크.txt"), F_OK) == 0)
    }

    /// Two links to one file are two names: each is renamed, and the file stays one file.
    @Test func everyHardLinkIsRenamed() throws {
        let folder = try TemporaryFolder()
        let base = folder.url.path + "/"
        create(base + nfd("원본.txt"))
        #expect(link(base + nfd("원본.txt"), base + nfd("짝.txt")) == 0)

        let result = convert(plan([folder.url]), .compose)

        #expect(result.items.allSatisfy { $0.failure == nil })
        #expect(try names(in: folder.url) == Set(["원본.txt", "짝.txt"].map { Array(nfc($0).unicodeScalars) }))
        var first = stat(), second = stat()
        #expect(lstat(base + nfc("원본.txt"), &first) == 0 && lstat(base + nfc("짝.txt"), &second) == 0)
        #expect(first.st_ino == second.st_ino && first.st_nlink == 2)
    }

    // MARK: - The longest names

    /// A name is 255 UTF-16 units at most: 85 of these syllables decomposed, 765 bytes.
    @Test func theLongestDecomposedNameComposes() throws {
        let folder = try TemporaryFolder()
        let name = String(repeating: "한", count: 85)
        create(folder.url.path + "/" + nfd(name))

        let result = convert(plan([folder.url]), .compose)

        #expect(result.items.allSatisfy { $0.failure == nil })
        #expect(try names(in: folder.url) == [Array(nfc(name).unicodeScalars)])
    }

    /// A composed name can have more syllables than fit decomposed. It stays as it is, and says why.
    @Test func aNameTooLongToDecomposeStays() throws {
        let folder = try TemporaryFolder()
        let name = String(repeating: "한", count: 86)
        create(folder.url.path + "/" + nfc(name))

        let result = convert(plan([folder.url]), .decompose)

        #expect(result.items.compactMap(\.failure).map(\.code) == [Int(ENAMETOOLONG)])
        #expect(try names(in: folder.url) == [Array(nfc(name).unicodeScalars)])
    }

    // MARK: - Folders deeper than a path is long

    @Test(arguments: [NormalizationDirection.compose, .decompose])
    func everyFolderHoweverDeepIsReadAndRenamedInOneGo(direction: NormalizationDirection) throws {
        let folder = try TemporaryFolder()
        let deep = DeepFolders(in: folder.url, file: nfd("문서.txt"))

        var result = convert(plan([folder.url]), .compose)
        #expect(result.scanFailures.isEmpty)
        #expect(result.items.count { $0.state == .composed } == DeepFolders.depth + 1)
        #expect(result.items.allSatisfy { $0.failure == nil })
        #expect(try names(in: deep.last) == [Array(nfc("문서.txt").unicodeScalars)])

        if direction == .decompose {
            result = convert(plan([folder.url]), .decompose)
            #expect(result.items.count { $0.state == .decomposed } == DeepFolders.depth + 1)
            #expect(result.items.allSatisfy { $0.failure == nil })
            #expect(try names(in: deep.last) == [Array(nfd("문서.txt").unicodeScalars)])
        }
    }

    /// The mark of a download survives there too, though Foundation can't be handed the path.
    @Test func aDownloadThatDeepKeepsItsMark() throws {
        let folder = try TemporaryFolder()
        let name = nfd("실행.command")
        let deep = DeepFolders(in: folder.url, file: name)
        let attribute = "com.apple.quarantine"
        let value = Array("0083;66000000;Safari;8B0E3E9C-6C2F-4D55-9E0B-3A4C1C0F7A11".utf8)
        #expect(setxattr(deep.last.path + "/" + name, attribute, value, value.count, 0, 0) == 0)
        let losingTheMark = FileSystemRepository(renameExclusively: { old, new in
            guard renamex_np(old, new, UInt32(RENAME_EXCL)) == 0 else { return -1 }
            removexattr(new, "com.apple.quarantine", XATTR_NOFOLLOW)
            return 0
        })

        let result = NormalizePlanUseCase(fileSystem: losingTheMark)(plan([folder.url]), direction: .compose)

        #expect(result.items.allSatisfy { $0.failure == nil })
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = getxattr(deep.last.path + "/" + nfc("실행.command"), attribute, &buffer, buffer.count, 0, 0)
        #expect(count > 0 && String(decoding: buffer[..<max(count, 0)], as: UTF8.self)
            .hasSuffix("8B0E3E9C-6C2F-4D55-9E0B-3A4C1C0F7A11"))
    }

    /// Finder is shown the nearest folder it can be handed, and any other item as itself.
    @Test func whatIsTooDeepForFinderIsShownByItsFolder() throws {
        let folder = try TemporaryFolder()
        let deep = DeepFolders(in: folder.url, file: nfd("문서.txt"))
        let file = try #require(plan([folder.url]).items.first { !$0.isDirectory }).url

        let shown = FinderRevealing.withinReach(file)

        #expect(shown.path != file.path && file.path.hasPrefix(shown.path + "/"))
        #expect(FileManager.default.fileExists(atPath: shown.path))
        #expect(shown.path.decomposedStringWithCanonicalMapping.utf8.count < Int(PATH_MAX))
        #expect(shown.appendingPathComponent("프로젝트자료정리").path.decomposedStringWithCanonicalMapping.utf8.count
            >= Int(PATH_MAX))
        #expect(FinderRevealing.withinReach(folder.url) == folder.url)
        withExtendedLifetime(deep) {}
    }

    @Test func aFileThatDeepIsReadForItsRowAndItsArchive() throws {
        let folder = try TemporaryFolder()
        let deep = DeepFolders(in: folder.url, file: nfd("문서.txt"))
        try Data("내용".utf8).write(to: deep.last.appendingPathComponent("문서.txt"))
        let file = try #require(plan([folder.url]).items.first { !$0.isDirectory })

        let metadata = ResourceValuesMetadataReader().metadata(of: file.url)
        #expect(metadata?.size == 6)
        #expect(metadata?.modified != nil)

        let archive = folder.url.appendingPathComponent("a.zip")
        try ZipArchiveWriter(timeZone: .gmt).write([ArchiveEntry(path: "a.txt", source: file.url, isDirectory: false)],
                                                   to: archive) { _ in }
        // Nothing is compressed out of six bytes: they are in the archive as they are.
        #expect(try Data(contentsOf: archive).range(of: Data("내용".utf8)) != nil)
        withExtendedLifetime(deep) {}
    }
}

/// Twenty-five folders, one in another, with decomposed names — 1,350 bytes of path — and a file in the last. Made and
/// removed a step at a time, as the Finder can and a path can't.
private final class DeepFolders {
    static let depth = 25
    private static let level = "프로젝트자료정리".decomposedStringWithCanonicalMapping

    private let top: URL
    private let file: String
    /// The last folder by its number, which is where a test reaches it.
    let last: URL

    init(in top: URL, file: String) {
        self.top = top
        self.file = file
        var directory = open(top.path, O_RDONLY | O_DIRECTORY)
        for _ in 0..<Self.depth {
            mkdirat(directory, Self.level, 0o755)
            let next = openat(directory, Self.level, O_RDONLY | O_DIRECTORY)
            close(directory)
            directory = next
        }
        close(openat(directory, file, O_CREAT | O_EXCL | O_WRONLY, 0o755))
        var info = stat()
        fstat(directory, &info)
        close(directory)
        last = URL(fileURLWithPath: "/.vol/\(info.st_dev)/\(info.st_ino)", isDirectory: true)
    }

    deinit {
        var directories = [open(top.path, O_RDONLY | O_DIRECTORY)]
        for _ in 0..<Self.depth { directories.append(openat(directories.last!, Self.level, O_RDONLY | O_DIRECTORY)) }
        unlinkat(directories.last!, file, 0)
        while directories.count > 1 {
            close(directories.removeLast())
            unlinkat(directories.last!, Self.level, AT_REMOVEDIR)
        }
        close(directories[0])
    }
}
