import Domain
import Fakes
import Foundation
@testable import Presentation
import Testing

/// Display-sort semantics for the table's header-click sorting: Finder's
/// natural name ordering, the attention-first status ranking, and the
/// nil handling for metadata (directories have no size, unreadable items
/// no dates). Metadata cases are fed through the cache's test seam —
/// no filesystem involved.
struct ItemSortComparatorTests {
    private let details = FileDetails(readMetadata: ReadFileMetadataUseCase(reader: FakeMetadataReader()),
                                      language: .fixed)

    private func item(
        _ name: String,
        path: String = "/t",
        isDirectory: Bool = false,
        state: NormalizationItem.State? = nil,
        fails: Bool = false
    ) -> ItemRow {
        var item = NormalizationItem(
            id: UUID(), url: URL(fileURLWithPath: "\(path)/\(name)"),
            rawName: name,
            isDirectory: isDirectory
        )
        if let state { item.state = state }
        if fails { item.failure = FileFailure.fake(.fileWriteNoPermission) }
        return ItemRow(item)
    }

    private func comparator(_ field: ItemSortComparator.Field, _ order: SortOrder) -> ItemSortComparator {
        ItemSortComparator(field: field, order: order, details: details)
    }

    @Test func nameSortIsNaturalLikeFinder() {
        let sort = comparator(.name, .forward)
        let sorted = [item("파일 10"), item("파일 2"), item("파일 1")].sorted(using: sort)
        #expect(sorted.map(\.currentName) == ["파일 1", "파일 2", "파일 10"])
    }

    /// Names sort as they read, not by the `:` a `/` is on disk: a `.` comes between the two.
    @Test func nameSortGoesByWhatIsShown() {
        let sorted = [item("16:9"), item("16.9")].sorted(using: comparator(.name, .forward))
        #expect(sorted.map(\.shownName) == ["16.9", "16/9"])
    }

    @Test func reverseOrderFlipsTheResult() {
        let sort = comparator(.name, .reverse)
        let sorted = [item("a"), item("c"), item("b")].sorted(using: sort)
        #expect(sorted.map(\.currentName) == ["c", "b", "a"])
    }

    @Test func statusSortPutsAttentionFirst() {
        // failed < decomposed < composed < neutral on ascending.
        let composed = item("b\u{AC00}", state: .composed)  // NFC Hangul → .composed
        let decomposed = item("a\u{1100}\u{1161}")  // NFD jamo → .decomposed
        let neutral = item("plain.txt")             // ASCII → .neutral
        let failed = item("z\u{1100}\u{1161}", fails: true)

        let sort = comparator(.status, .forward)
        let sorted = [neutral, composed, decomposed, failed].sorted(using: sort)
        #expect(sorted.map(\.currentName)
                == [failed, decomposed, composed, neutral].map(\.currentName))
    }

    @Test func sizeSortClustersDirectoriesBelowEveryFile() {
        let small = item("small")
        let big = item("big")
        let folder = item("folder", isDirectory: true)
        let cache = details
        cache.seed(FileInfo(size: 10), for: small.url)
        cache.seed(FileInfo(size: 999), for: big.url)
        cache.seed(FileInfo(size: nil), for: folder.url)

        let ascending = [big, folder, small]
            .sorted(using: comparator(.size, .forward))
        #expect(ascending.map(\.currentName) == ["folder", "small", "big"])

        let descending = [big, folder, small]
            .sorted(using: comparator(.size, .reverse))
        #expect(descending.map(\.currentName) == ["big", "small", "folder"])
    }

    @Test func dateSortTreatsUnresolvableAsOldest() {
        let old = item("old")
        let new = item("new")
        let unknown = item("unknown")
        let cache = details
        cache.seed(FileInfo(modified: Date(timeIntervalSince1970: 1_000)), for: old.url)
        cache.seed(FileInfo(modified: Date(timeIntervalSince1970: 2_000)), for: new.url)
        cache.seed(FileInfo(modified: nil), for: unknown.url)

        let newestFirst = [old, unknown, new]
            .sorted(using: comparator(.dateModified, .reverse))
        #expect(newestFirst.map(\.currentName) == ["new", "old", "unknown"])
    }

    /// The other two dates sort the same way, each by its own key: a file with all three is placed by the one asked.
    @Test(arguments: [ItemSortComparator.Field.dateCreated, .dateAdded])
    func theOtherDatesSortByTheirOwnKey(field: ItemSortComparator.Field) {
        func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }
        let first = item("first"), second = item("second"), unknown = item("unknown")
        // The modified date runs the other way, so a sort that read it would come out reversed.
        details.seed(FileInfo(modified: at(9_000), created: at(1_000), added: at(1_000)), for: first.url)
        details.seed(FileInfo(modified: at(1_000), created: at(2_000), added: at(2_000)), for: second.url)
        details.seed(FileInfo(modified: at(5_000)), for: unknown.url)

        let oldestFirst = [second, unknown, first].sorted(using: comparator(field, .forward))
        #expect(oldestFirst.map(\.currentName) == ["unknown", "first", "second"])
        let newestFirst = [second, unknown, first].sorted(using: comparator(field, .reverse))
        #expect(newestFirst.map(\.currentName) == ["second", "first", "unknown"])
    }

    /// Kinds sort as text in the user's language, numbers naturally; a file whose kind isn't known comes first.
    @Test func kindSortIsByTheKindsName() {
        let image = item("a"), text = item("b"), tenth = item("c"), second = item("d"), unknown = item("e")
        details.seed(FileInfo(kind: "JPEG image"), for: image.url)
        details.seed(FileInfo(kind: "Plain Text"), for: text.url)
        details.seed(FileInfo(kind: "Format 10"), for: tenth.url)
        details.seed(FileInfo(kind: "Format 2"), for: second.url)
        details.seed(FileInfo(), for: unknown.url)

        let sorted = [text, tenth, unknown, image, second].sorted(using: comparator(.kind, .forward))
        #expect(sorted.map(\.currentName) == ["e", "d", "c", "a", "b"])
    }

    /// A sort reads the files' metadata only for the columns that show it, so the others sort without touching the
    /// disk.
    @Test func onlyTheMetadataColumnsReadTheDisk() {
        let reading: [ItemSortComparator.Field] = [.kind, .size, .dateModified, .dateCreated, .dateAdded]
        for field in [ItemSortComparator.Field.name, .status, .path] + reading {
            #expect(field.readsMetadata == reading.contains(field), "\(field)")
        }
    }

    /// What a cell shows is read afresh, and a folder has no size there either; a size reads as Finder writes it, in
    /// the user's language.
    @Test func aFolderHasNoSizeAndASizeReadsAsFinderWritesIt() {
        let file = item("a.txt"), folder = item("in", isDirectory: true), gone = item("gone.txt")
        let reader = FakeMetadataReader([file.url.path: FileMetadata(kind: "Text", size: 1_500_000),
                                         folder.url.path: FileMetadata(kind: "Folder", size: 4_096)])
        let details = FileDetails(readMetadata: ReadFileMetadataUseCase(reader: reader), language: .fixed)

        #expect(details.current(of: file) == FileInfo(kind: "Text", size: 1_500_000))
        #expect(details.current(of: folder) == FileInfo(kind: "Folder"))
        #expect(details.sortKey(of: folder) == FileInfo(kind: "Folder"))
        #expect(details.current(of: gone) == nil)
        #expect(details.sizeText(1_500_000)
                == ByteCountFormatStyle(style: .file, locale: Locale(identifier: "ko_KR")).format(1_500_000))
        #expect(details.sizeText(1_500_000).contains("1.5"))
    }

    /// The path column sorts by the folder a file is in, not by its own name — naturally, like the names.
    @Test func pathSortIsByTheFolder() {
        let sorted = [item("a", path: "/t/part 10"), item("z", path: "/t/part 2"), item("m", path: "/s")]
            .sorted(using: comparator(.path, .forward))
        #expect(sorted.map(\.url.path) == ["/s/m", "/t/part 2/z", "/t/part 10/a"])
        #expect(sorted.map(\.folderPath) == ["/s", "/t/part 2", "/t/part 10"])
    }
}
