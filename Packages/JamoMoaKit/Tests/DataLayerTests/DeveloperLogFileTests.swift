@testable import DataLayer
import Domain
import Foundation
import Testing

/// The developer log's file: JSON lines, ISO 8601 times, a bad line skipped.
struct DeveloperLogFileTests {
    private static let seoul = TimeZone(identifier: "Asia/Seoul")!
    private static let heading = DeveloperLogCopyHeading(
        app: "JamoMoa", version: "1.2.3", build: "45", bundleIdentifier: "com.example.JamoMoa",
        system: OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 0))

    /// A saved copy is plain UTF-8 text: the heading, then a line per entry — its time in the user's time zone, two
    /// spaces, the message — each ending in a line break.
    @Test func aCopyIsTheHeadingThenALinePerEntryAsUTF8() throws {
        let folder = try TemporaryFolder()
        let copy = folder.url.appendingPathComponent("JamoMoa-log.txt")
        let log = DeveloperLogFile(folder: folder.url, timeZone: Self.seoul, heading: Self.heading)
        let entries = [DeveloperLogEntry(timestamp: Date(timeIntervalSince1970: 1_764_032_400), message: "한글 ㅎㅏㄴ"),
                       DeveloperLogEntry(timestamp: Date(timeIntervalSince1970: 1_764_032_409), message: "  spaced  ")]

        try log.saveCopy(entries, to: copy)

        #expect(try Data(contentsOf: copy)
                == Data(("JamoMoa 1.2.3 (45) · com.example.JamoMoa · macOS 27.2\n"
                         + "2025-11-25 10:00:00  한글 ㅎㅏㄴ\n2025-11-25 10:00:09    spaced  \n").utf8))
        #expect(log.copyFileExtension == "txt")
    }

    /// The heading names the build and the macOS it runs on. A part the bundle doesn't name is left out, and a patch
    /// version shows only when it isn't 0.
    @Test func theHeadingNamesTheBuildAndTheSystem() {
        let system = { (major: Int, minor: Int, patch: Int) in
            OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
        }
        #expect(DeveloperLogCopyHeading(app: "JamoMoa", version: "0.9.18", build: "18",
                                        bundleIdentifier: "com.example.JamoMoa.direct", system: system(14, 7, 1)).line
                == "JamoMoa 0.9.18 (18) · com.example.JamoMoa.direct · macOS 14.7.1")
        #expect(DeveloperLogCopyHeading(app: "JamoMoa", version: "", build: "", bundleIdentifier: "",
                                        system: system(27, 0, 0)).line
                == "JamoMoa · macOS 27.0")
    }

    /// The line's time is the one the window wrote before — `DateFormatter` with `yyyy-MM-dd HH:mm:ss` in the POSIX
    /// locale — at moments across a year, in time zones on both sides of UTC.
    @Test func aLinesTimeIsTheOneTheWindowWroteBefore() throws {
        let folder = try TemporaryFolder()
        for zone in ["Asia/Seoul", "America/Los_Angeles", "UTC", "Asia/Kolkata"] {
            let timeZone = try #require(TimeZone(identifier: zone))
            let before = DateFormatter()
            before.locale = Locale(identifier: "en_US_POSIX")
            before.timeZone = timeZone
            before.dateFormat = "yyyy-MM-dd HH:mm:ss"
            let log = DeveloperLogFile(folder: folder.url,
                                       timeZone: timeZone, heading: Self.heading)
            let moments = stride(from: 1_735_689_599.0, to: 1_767_225_600, by: 2_629_743.83).map(Date.init(timeIntervalSince1970:))
            let copy = folder.url.appendingPathComponent("\(zone.replacingOccurrences(of: "/", with: "-")).txt")

            try log.saveCopy(moments.map { DeveloperLogEntry(timestamp: $0, message: "m") }, to: copy)

            let expected = Self.heading.line + "\n" + moments.map { "\(before.string(from: $0))  m\n" }.joined()
            #expect(try String(contentsOf: copy, encoding: .utf8) == expected, "\(zone)")
        }
    }

    @Test func aCopyThatCantBeWrittenIsAFailure() throws {
        let folder = try TemporaryFolder()
        let log = DeveloperLogFile(folder: folder.url,
                                   timeZone: Self.seoul, heading: Self.heading)
        let nowhere = folder.url.appendingPathComponent("missing/folder/log.txt")

        #expect(throws: FileFailure.self) {
            try log.saveCopy([DeveloperLogEntry(timestamp: .distantPast, message: "x")], to: nowhere)
        }
    }

    @Test func appendsLoadsAndClears() throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent(DeveloperLogFile.fileName)
        let log = DeveloperLogFile(folder: folder.url, timeZone: Self.seoul, heading: Self.heading)
        let time = Date(timeIntervalSince1970: 1_700_000_000)

        log.append([DeveloperLogEntry(timestamp: time, message: "one")], keepingLast: 100)
        log.append([DeveloperLogEntry(timestamp: time, message: "two")], keepingLast: 100)
        #expect(log.load().map(\.message) == ["one", "two"])
        #expect(log.load().first?.timestamp == time)

        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.hasPrefix(#"{"#))
        #expect(text.contains("2023-11-14T22:13:20Z"))

        log.clear()
        #expect(log.load().isEmpty)
    }

    /// Past the limit, the latest lines only: what was kept goes oldest first, and a batch longer than the limit keeps
    /// its own latest.
    @Test func onlyTheLatestLinesAreKept() throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent(DeveloperLogFile.fileName)
        let log = DeveloperLogFile(folder: folder.url, timeZone: Self.seoul, heading: Self.heading)
        let entries = { (names: [String]) in names.map { DeveloperLogEntry(timestamp: .distantPast, message: $0) } }

        log.append(entries(["1", "2"]), keepingLast: 3)
        log.append(entries(["3"]), keepingLast: 3)
        #expect(log.load().map(\.message) == ["1", "2", "3"])

        log.append(entries(["4", "5"]), keepingLast: 3)
        #expect(log.load().map(\.message) == ["3", "4", "5"])

        log.append(entries(["6", "7", "8", "9"]), keepingLast: 3)
        #expect(log.load().map(\.message) == ["7", "8", "9"])
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(text.split(separator: "\n").count == 3)
        #expect(text.hasSuffix("\n"))
    }

    /// Each line is the JSON object an earlier build wrote — the same keys and values (an object's keys come out in no
    /// fixed order, before and after alike).
    @Test func eachLineIsTheJSONEarlierBuildsWrote() throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent(DeveloperLogFile.fileName)
        let log = DeveloperLogFile(folder: folder.url, timeZone: Self.seoul, heading: Self.heading)
        log.append([DeveloperLogEntry(timestamp: Date(timeIntervalSince1970: 1_764_000_000),
                                      message: #"first "quoted" / line"#),
                    DeveloperLogEntry(timestamp: Date(timeIntervalSince1970: 1_764_000_001.5), message: "한글 ㅎㅏㄴ")],
                   keepingLast: 100)
        log.append([DeveloperLogEntry(timestamp: Date(timeIntervalSince1970: 0), message: "")], keepingLast: 100)
        let earlier = #"""
        {"message":"first \"quoted\" \/ line","timestamp":"2025-11-24T16:00:00Z"}
        {"timestamp":"2025-11-24T16:00:01Z","message":"한글 ㅎㅏㄴ"}
        {"timestamp":"1970-01-01T00:00:00Z","message":""}

        """#

        let written = try String(contentsOf: file, encoding: .utf8)
        #expect(written.hasSuffix("\n"))
        #expect(written.contains(#"\/ line"#))                    // slashes escaped, as before
        let lines = { (text: String) in
            try text.split(separator: "\n").map {
                try JSONSerialization.jsonObject(with: Data($0.utf8)) as? NSDictionary
            }
        }
        #expect(try lines(written) == lines(earlier))
    }

    /// The log is kept in the folder it is given, which is made when it isn't there yet; with no folder nothing is
    /// kept, and nothing fails.
    @Test func theLogIsKeptInTheFolderItIsGiven() throws {
        let support = try TemporaryFolder()
        let folder = support.url.appending(path: "Made/Here", directoryHint: .isDirectory)
        let entry = DeveloperLogEntry(timestamp: Date(timeIntervalSince1970: 1_700_000_000), message: "kept")

        let log = DeveloperLogFile(folder: folder, timeZone: Self.seoul, heading: Self.heading)
        log.append([entry], keepingLast: 10)
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(DeveloperLogFile.fileName).path))
        #expect(DeveloperLogFile(folder: folder, timeZone: Self.seoul, heading: Self.heading).load() == [entry])

        let nowhere = DeveloperLogFile(folder: nil, timeZone: Self.seoul, heading: Self.heading)
        nowhere.append([entry], keepingLast: 10)
        #expect(nowhere.load().isEmpty)
    }

    @Test func aMalformedLineIsSkipped() throws {
        let folder = try TemporaryFolder()
        let file = folder.url.appendingPathComponent(DeveloperLogFile.fileName)
        let lines = #"""
        {"timestamp":"2023-11-14T22:13:20Z","message":"kept"}
        {"timestamp":"2023-11-14T22:13
        {"timestamp":"2023-11-14T22:13:21Z","message":"also kept"}
        """#
        try Data(lines.utf8).write(to: file)

        #expect(DeveloperLogFile(folder: folder.url, timeZone: Self.seoul, heading: Self.heading).load().map(\.message)
                == ["kept", "also kept"])
    }
}
