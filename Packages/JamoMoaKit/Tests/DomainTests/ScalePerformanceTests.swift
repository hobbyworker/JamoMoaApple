import Domain
import Fakes
import Foundation
import Testing

extension Tag {
    /// Scale/perf guards. Heavier than the rest of the suite; filter with
    /// `--skip ...`/test plans if you want a quick correctness-only run.
    @Tag static var performance: Self
}

/// Guards that the pipeline stays correct *and* fast on very large lists.
///
/// These are **algorithmic-complexity guards**, not micro-benchmarks: the time
/// ceilings are deliberately generous so they pass on slow / loaded CI, while a
/// quadratic regression (like the per-file rebase scan that once made a
/// whole-list convert O(n²) and took tens of seconds) blows right past them. For
/// precise timing, profile with Instruments instead.
@Suite(.tags(.performance))
struct ScalePerformanceTests {
    private let nfd = "한글".decomposedStringWithCanonicalMapping

    /// A flat folder of `count` decomposed files, built into a real plan.
    private func flatPlan(_ count: Int, in fs: InMemoryFileSystem) -> NormalizationPlan {
        var urls: [URL] = []
        urls.reserveCapacity(count)
        for i in 0..<count {
            let path = "/stress/\(nfd)_\(i).txt"
            fs.add(path)
            urls.append(URL(fileURLWithPath: path))
        }
        return BuildNormalizationPlanUseCase(fileSystem: fs, newID: SequentialIDs().source)(urls)
    }

    @Test func composesFiftyThousandFlatFilesWithoutQuadraticBlowup() {
        let fs = InMemoryFileSystem()
        let clock = ContinuousClock()

        let start = clock.now
        let plan = flatPlan(50_000, in: fs)
        let composed = NormalizePlanUseCase(fileSystem: fs)(plan, direction: .compose)
        let elapsed = clock.now - start

        #expect(plan.composableCount == 50_000)
        #expect(composed.composableCount == 0)   // all composed
        #expect(composed.failedCount == 0)
        // Linear work is ~1–2s; the old O(n) per-file rebase scan made this
        // O(n²) (~tens of seconds at 50k), so this ceiling catches that class.
        #expect(elapsed < .seconds(12))
    }

    @Test func roundTripsTwentyThousandWithoutBlowup() {
        let fs = InMemoryFileSystem()
        let plan = flatPlan(20_000, in: fs)
        let sut = NormalizePlanUseCase(fileSystem: fs)
        let clock = ContinuousClock()

        let start = clock.now
        let composed = sut(plan, direction: .compose)
        let decomposed = sut(composed, direction: .decompose)
        let recomposed = sut(decomposed, direction: .compose)
        let elapsed = clock.now - start

        #expect(recomposed.composableCount == 0)
        #expect(recomposed.failedCount == 0)
        #expect(elapsed < .seconds(12))
    }

    @Test func composesLargeNestedFolderWithoutBlowup() {
        // Exercises the *rebase* path: one folder with many decomposed children.
        // Composing the folder rebases all of them — must stay O(children), not
        // O(children²).
        let fs = InMemoryFileSystem()
        let dir = "/stress/\(nfd)_dir"
        fs.add(dir, isDirectory: true)
        for i in 0..<10_000 {
            fs.add("\(dir)/\(nfd)_\(i).txt")
        }
        let plan = BuildNormalizationPlanUseCase(fileSystem: fs, newID: SequentialIDs().source)([
            URL(fileURLWithPath: dir)
        ])
        let clock = ContinuousClock()

        let start = clock.now
        let composed = NormalizePlanUseCase(fileSystem: fs)(plan, direction: .compose)
        let elapsed = clock.now - start

        #expect(composed.composableCount == 0)
        #expect(composed.failedCount == 0)
        #expect(composed.items.count == 10_001) // 10k files + the folder
        #expect(elapsed < .seconds(12))
    }

    /// Many folders with little in each: every folder's rename moves what is in it, and following that must not take the
    /// number of folders times the number of items. And a selection finds each of its items without a search of the list.
    @Test func composesThousandsOfFoldersWithoutBlowup() {
        var items: [NormalizationItem] = []
        let newID = SequentialIDs().source
        for folder in 0..<3_000 {
            let path = "/stress/\(nfd)_\(folder)"
            for file in 0..<20 {
                items.append(NormalizationItem(id: newID(), url: URL(fileURLWithPath: "\(path)/\(file).txt"),
                                               rawName: "\(file).txt", isDirectory: false))
            }
            items.append(NormalizationItem(id: newID(), url: URL(fileURLWithPath: path),
                                           rawName: "\(nfd)_\(folder)", isDirectory: true))
        }
        let clock = ContinuousClock()

        let start = clock.now
        let plan = NormalizationPlan(items: items)
        let composed = NormalizePlanUseCase(fileSystem: AnyNameGoes())(plan, itemIDs: items.map(\.id), direction: .compose)
        let elapsed = clock.now - start

        #expect(composed.composableCount == 0)
        #expect(composed.items[0].url.path.unicodeScalars.elementsEqual("/stress/한글_0/0.txt".unicodeScalars))
        #expect(composed.items.last?.url.path.unicodeScalars.elementsEqual("/stress/한글_2999".unicodeScalars) == true)
        #expect(elapsed < .seconds(12))
    }

    /// A disk that takes every rename and costs nothing: what is timed is the run itself.
    private struct AnyNameGoes: FileSystemGateway {
        func rawEntry(at url: URL) throws(FileFailure) -> RawEntry { throw .fake(.fileNoSuchFile) }
        func rawEntries(inDirectory url: URL) throws(FileFailure) -> [RawEntry] { [] }
        func rename(_ currentName: String, in folder: URL, to newName: String) throws(FileFailure) {}
        func isSameItem(_ one: URL, _ other: URL) -> Bool { false }
        func isInside(_ place: URL, folder: URL) -> Bool { false }
        func endRenames() {}
    }
}
