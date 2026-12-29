import Domain
import Fakes
import Foundation
import Testing

/// Converting a selection: the given items, one by one, in the order given —
/// each on the plan the previous ones left.
struct SelectionConversionTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    private final class TickBox: @unchecked Sendable {
        // `@unchecked Sendable`: written by the synchronous run, read after it.
        var ticks: [Int] = []
    }

    @Test func convertsTheSelectionAndRebasesUnderARenamedFolder() {
        let fs = InMemoryFileSystem()
        let dir = "/s/\(nfd)"
        fs.add(dir, isDirectory: true)
        fs.add("\(dir)/\(nfd).txt")
        fs.add("/s/\(nfd)-other.txt")
        let plan = BuildNormalizationPlanUseCase(fileSystem: fs, newID: SequentialIDs().source)([URL(fileURLWithPath: dir),
                                                                  URL(fileURLWithPath: "/s/\(nfd)-other.txt")])
        // Child, then its folder — the plan's own order — but not the other file.
        let selection = plan.eligibleIDs(among: Set(plan.items.prefix(2).map(\.id)), for: .compose)
        let box = TickBox()

        let result = NormalizePlanUseCase(fileSystem: fs)(plan, itemIDs: selection, direction: .compose,
                                                          onProgress: { box.ticks.append($0) })

        #expect(fs.exists("/s/\(nfc)/\(nfc).txt"))
        #expect(fs.exists("/s/\(nfd)-other.txt"))
        #expect(result.items.filter { $0.state == .composed }.count == 2)
        #expect(box.ticks == [2])                           // one final tick for a short run
    }
}
