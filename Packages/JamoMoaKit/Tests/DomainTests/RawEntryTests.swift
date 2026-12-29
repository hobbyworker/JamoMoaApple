import Domain
import Testing

/// What the file system's facts about an entry mean.
struct RawEntryTests {
    /// Hidden the way the file manager hides it: a name that starts with a dot, or the hidden flag. A dot further in
    /// hides nothing.
    @Test func hiddenByALeadingDotOrTheFlag() {
        let cases: [(String, Bool, Bool)] = [
            (".DS_Store", false, true),
            ("Icon\r", true, true),             // a folder's custom icon file: flagged, no dot
            (".config", true, true),
            ("한글.txt", false, false),
            ("archive.tar.gz", false, false),
        ]
        for (name, flag, hidden) in cases {
            let entry = RawEntry(rawName: name, isDirectory: false, hasHiddenFlag: flag)
            #expect(entry.isHidden == hidden, "\(name)")
        }
    }
}
