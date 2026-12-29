@testable import DataLayer
import Domain
import Foundation
import os
import Testing

/// The POSIX gateway against a real folder: names come back with the bytes on
/// disk, and a rename writes exactly the bytes asked for.
struct FileSystemRepositoryTests {
    private let nfc = "한글"
    private var nfd: String { "한글".decomposedStringWithCanonicalMapping }

    @Test func readsAndWritesTheExactBytes() throws {
        let folder = try TemporaryFolder()
        // FileManager decomposes the name it creates — the NFD case on disk.
        _ = folder.file("\(nfd).txt")
        let repository = FileSystemRepository()

        let listed = try repository.rawEntries(inDirectory: folder.url)
        #expect(listed.count == 1)
        #expect(Array(listed[0].rawName.unicodeScalars) == Array("\(nfd).txt".unicodeScalars))

        try repository.rename(listed[0].rawName, in: folder.url, to: "\(nfc).txt")

        let entry = try repository.rawEntry(at: folder.url.appendingPathComponent("\(nfc).txt"))
        #expect(Array(entry.rawName.unicodeScalars) == Array("\(nfc).txt".unicodeScalars))
        #expect(!entry.isDirectory)
        #expect(!entry.isHidden)
    }

    /// On a real disk, end to end and both ways: a composed name decomposes, and composes back, each time to the bytes
    /// asked for. A `URL`'s path decomposes the names in it, so the name a file has now can't be read off its `URL` —
    /// renaming from the decomposed spelling to the decomposed spelling is, to the kernel, no rename at all, and it
    /// says so by succeeding.
    @Test func aComposedNameDecomposesOnDiskAndComposesBack() throws {
        let folder = try TemporaryFolder()
        let composed = "\("한글".precomposedStringWithCanonicalMapping).txt"
        let decomposed = "\("한글".decomposedStringWithCanonicalMapping).txt"
        // The C call writes the bytes it is given; the file manager would decompose them.
        let descriptor = open(folder.url.path + "/" + composed, O_CREAT | O_WRONLY, 0o644)
        #expect(descriptor >= 0)
        close(descriptor)
        let repository = FileSystemRepository()
        let onDisk = { try repository.rawEntries(inDirectory: folder.url).map { Array($0.rawName.unicodeScalars) } }
        #expect(try onDisk() == [Array(composed.unicodeScalars)])

        let build = BuildNormalizationPlanUseCase(fileSystem: repository, newID: { UUID() })
        let normalize = NormalizePlanUseCase(fileSystem: repository)

        let afterDecompose = normalize(build([folder.url]), direction: .decompose)
        #expect(afterDecompose.items.allSatisfy { $0.failure == nil })
        #expect(try onDisk() == [Array(decomposed.unicodeScalars)])

        let afterCompose = normalize(afterDecompose, direction: .compose)
        #expect(afterCompose.items.allSatisfy { $0.failure == nil })
        #expect(try onDisk() == [Array(composed.unicodeScalars)])
    }

    @Test func dotFilesAreHiddenAndFoldersAreFolders() throws {
        let folder = try TemporaryFolder()
        _ = folder.file(".hidden")
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("sub"),
                                                withIntermediateDirectories: false)
        let entries = try FileSystemRepository().rawEntries(inDirectory: folder.url)
            .sorted { $0.rawName < $1.rawName }

        #expect(entries.map(\.rawName) == [".hidden", "sub"])
        #expect(entries[0].isHidden)
        #expect(entries[1].isDirectory)
    }

    /// One item and a folder's listing hand over the same facts for the same entry — the exact name, the kind and the
    /// hidden flag — so the Domain treats it the same whichever way it arrived. The flag is the file system's, set the
    /// way the file manager hides an item (`chflags hidden`); a symlink is itself, never its target.
    @Test func bothPathsReadTheSameFacts() throws {
        let folder = try TemporaryFolder()
        let manager = FileManager.default
        _ = folder.file("plain.txt")
        _ = folder.file(".dotted")
        let flagged = folder.file("\(nfd)-flagged.txt")
        #expect(chflags(flagged.path, UInt32(UF_HIDDEN)) == 0)
        let flaggedFolder = folder.url.appendingPathComponent("flagged-folder")
        try manager.createDirectory(at: flaggedFolder, withIntermediateDirectories: false)
        #expect(chflags(flaggedFolder.path, UInt32(UF_HIDDEN)) == 0)
        try manager.createDirectory(at: folder.url.appendingPathComponent("folder"), withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: folder.url.appendingPathComponent("link"), withDestinationURL: flaggedFolder)
        #expect(mkfifo(folder.url.appendingPathComponent("pipe").path, 0o644) == 0)
        let repository = FileSystemRepository()

        let listed = try repository.rawEntries(inDirectory: folder.url)
        #expect(listed.count == 7)
        for entry in listed {
            let single = try repository.rawEntry(at: folder.url.appendingPathComponent(entry.rawName))
            #expect(Array(single.rawName.unicodeScalars) == Array(entry.rawName.unicodeScalars), "\(entry.rawName)")
            #expect(single.isDirectory == entry.isDirectory, "\(entry.rawName)")
            #expect(single.hasHiddenFlag == entry.hasHiddenFlag, "\(entry.rawName)")
            #expect(single.isSpecialFile == entry.isSpecialFile, "\(entry.rawName)")
        }

        let byName = Dictionary(uniqueKeysWithValues: listed.map { (String($0.rawName.unicodeScalars), $0) })
        #expect(byName["\(nfd)-flagged.txt"]?.hasHiddenFlag == true)
        #expect(byName["flagged-folder"]?.hasHiddenFlag == true)
        #expect(byName["flagged-folder"]?.isDirectory == true)
        #expect(byName["plain.txt"]?.hasHiddenFlag == false)
        #expect(byName[".dotted"]?.hasHiddenFlag == false)    // hidden by its name — the Domain's reading
        #expect(byName["link"]?.isDirectory == false)         // the link itself, not the folder it points to
        #expect(byName["link"]?.hasHiddenFlag == false)       // nor the target's flag
        // A pipe has a name and no contents; a file, a folder and a link aren't such.
        #expect(listed.filter(\.isSpecialFile).map(\.rawName) == ["pipe"])
        #expect(byName["pipe"]?.isDirectory == false)
    }

    /// On a real disk, end to end: a decomposed name the file manager hides is left out whether the file is dropped
    /// itself or its folder is — and so a whole-list compose can't rename it. The visible file beside it is listed.
    @Test func aFlagHiddenFileIsLeftOutEitherWay() throws {
        let folder = try TemporaryFolder()
        let hidden = folder.file("\(nfd)-hidden.txt")
        #expect(chflags(hidden.path, UInt32(UF_HIDDEN)) == 0)
        _ = folder.file("\(nfd)-shown.txt")
        let build = BuildNormalizationPlanUseCase(fileSystem: FileSystemRepository(), newID: { UUID() })

        #expect(build([hidden]).items.isEmpty)
        let names = build([folder.url]).items.filter { !$0.isDirectory }.map(\.currentName)
        #expect(names.count == 1)
        #expect(Array(names.first?.unicodeScalars ?? "".unicodeScalars) == Array("\(nfd)-shown.txt".unicodeScalars))
    }

    /// A listing longer than one batch of the attribute call comes back whole, every name with its bytes.
    @Test func aLongListingComesBackWhole() throws {
        let folder = try TemporaryFolder()
        // 25 decomposed syllables — 225 bytes, near the longest name APFS takes — so a batch holds only some hundreds.
        let stem = String(repeating: "한", count: 25).decomposedStringWithCanonicalMapping
        let names = (0..<3_000).map { "\(stem)_\($0).txt" }
        for name in names { _ = folder.file(name) }

        let listed = try FileSystemRepository().rawEntries(inDirectory: folder.url)

        #expect(listed.count == names.count)
        #expect(Set(listed.map { Array($0.rawName.unicodeScalars) }) == Set(names.map { Array($0.unicodeScalars) }))
    }

    @Test func aRenameNeverReplacesAnotherFile() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("a".utf8))
        let other = folder.file("b.txt", contents: Data("b".utf8))

        #expect {
            try FileSystemRepository().rename("a.txt", in: folder.url, to: "b.txt")
        } throws: { error in
            let failure = error as? FileFailure
            return failure?.domain == NSPOSIXErrorDomain && failure?.code == Int(EEXIST)
        }
        // Both are still there, each with its own contents.
        #expect(try Data(contentsOf: source) == Data("a".utf8))
        #expect(try Data(contentsOf: other) == Data("b".utf8))
    }

    /// A repository on a volume that has no exclusive rename — FAT, exFAT, some network volumes: the exclusive call
    /// answers "not supported", and the repository looks before it renames.
    private var withoutExclusiveRename: FileSystemRepository {
        FileSystemRepository(renameExclusively: { _, _ in
            errno = ENOTSUP
            return -1
        })
    }

    /// Without the exclusive rename another file under the new name still stays: the rename is refused as the
    /// exclusive one refuses it, and says the name is taken.
    @Test func withoutAnExclusiveRenameAnotherFileStillStays() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("a".utf8))
        let other = folder.file("b.txt", contents: Data("b".utf8))

        #expect {
            try withoutExclusiveRename.rename("a.txt", in: folder.url, to: "b.txt")
        } throws: { error in
            let failure = error as? FileFailure
            return failure?.domain == NSPOSIXErrorDomain && failure?.code == Int(EEXIST) && failure?.cause == .nameIsTaken
        }
        #expect(try Data(contentsOf: source) == Data("a".utf8))
        #expect(try Data(contentsOf: other) == Data("b".utf8))
    }

    /// The same name in its other form is the item itself, not another one: that rename goes through, and writes the
    /// bytes asked for.
    @Test func withoutAnExclusiveRenameANameStillChangesForm() throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        let repository = withoutExclusiveRename

        try repository.rename("\(nfd).txt", in: folder.url, to: "\(nfc).txt")

        let listed = try repository.rawEntries(inDirectory: folder.url)
        #expect(listed.count == 1)
        #expect(Array(listed[0].rawName.unicodeScalars) == Array("\(nfc).txt".unicodeScalars))
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("\(nfc).txt")) == Data("x".utf8))
    }

    /// Where the exclusive rename counts the item's own other spelling as taken — Mac OS Extended and UDF volumes
    /// answer "exists" — the destination is looked at, found to be the item itself, and the name changes form. A
    /// different file there still stays.
    @Test func anExclusiveRenameThatCountsTheItemItselfAsTakenIsLookedInto() throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        let other = folder.file("b.txt", contents: Data("b".utf8))
        let repository = FileSystemRepository(renameExclusively: { _, _ in
            errno = EEXIST
            return -1
        })

        try repository.rename("\(nfd).txt", in: folder.url, to: "\(nfc).txt")
        let names = try repository.rawEntries(inDirectory: folder.url).map(\.rawName)
        #expect(names.contains { Array($0.unicodeScalars) == Array("\(nfc).txt".unicodeScalars) })

        #expect {
            try repository.rename("\(nfc).txt", in: folder.url, to: "b.txt")
        } throws: { error in
            (error as? FileFailure)?.cause == .nameIsTaken
        }
        #expect(try Data(contentsOf: other) == Data("b".utf8))
    }

    /// Two names of one file — two links — are two entries, though they resolve to one identity: the other name
    /// stays, as it does under the exclusive rename.
    @Test func withoutAnExclusiveRenameAnotherLinkToTheFileStillStays() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("a".utf8))
        let other = folder.url.appendingPathComponent("b.txt")
        #expect(link(source.path, other.path) == 0)

        for repository in [withoutExclusiveRename, FileSystemRepository()] {
            #expect {
                try repository.rename("a.txt", in: folder.url, to: "b.txt")
            } throws: { error in
                (error as? FileFailure)?.cause == .nameIsTaken
            }
            #expect(try FileSystemRepository().rawEntries(inDirectory: folder.url).map(\.rawName).sorted()
                == ["a.txt", "b.txt"])
        }
    }

    /// A free name is taken, and a missing item is reported as missing.
    @Test func withoutAnExclusiveRenameTheRestIsAsBefore() throws {
        let folder = try TemporaryFolder()
        _ = folder.file("a.txt", contents: Data("a".utf8))

        try withoutExclusiveRename.rename("a.txt", in: folder.url, to: "c.txt")
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("c.txt")) == Data("a".utf8))

        #expect {
            try withoutExclusiveRename.rename("missing.txt", in: folder.url, to: "other.txt")
        } throws: { error in
            let failure = error as? FileFailure
            return failure?.code == Int(ENOENT) && failure?.cause == .notFound
        }
    }

    /// How a volume keeps names, by its file system's name alone: FAT, exFAT, UDF and SMB shares composed, Mac OS
    /// Extended decomposed, and the rest — a Mac's own APFS among them — left open.
    @Test func aVolumesWayWithNamesGoesByItsFileSystem() {
        for type in ["exfat", "msdos", "udf", "smbfs"] {
            #expect(FileSystemRepository.nameKeeping(volumeType: type) == .composed)
        }
        #expect(FileSystemRepository.nameKeeping(volumeType: "hfs") == .decomposed)
        for type in ["apfs", "nfs", "ntfs", ""] {
            #expect(FileSystemRepository.nameKeeping(volumeType: type) == .asWritten)
        }
    }

    /// Where the type leaves it open, the names tell: looked up under its other spelling, a name that isn't there —
    /// or is another item — shows the two spellings are two names. The first name that has two spellings and is
    /// found under its own decides.
    @Test func lookingANameUpUnderItsOtherSpellingTellsWhetherTheTwoAreApart() {
        typealias Identity = FileSystemRepository.FileIdentity
        let one = Identity(device: 1, file: 10), other = Identity(device: 1, file: 11)
        func scalars(_ text: String) -> [Unicode.Scalar] { Array(text.unicodeScalars) }
        func spellings(_ names: [String], _ found: [(String, Identity)],
                       listing: [String]?? = .none) -> FileSystemRepository.Spellings {
            // The names looked at are the folder's, unless the test says what the folder lists.
            FileSystemRepository.spellings(of: names, listing: { listing ?? names }) { name in
                if let hit = found.first(where: { scalars($0.0) == scalars(name) }) { return hit.1 }
                errno = ENOENT
                return nil
            }
        }

        // The other spelling is no name there: apart. Whichever spelling is the one stored.
        #expect(spellings(["a.txt", "\(nfd).txt"], [("\(nfd).txt", one)]) == .apart)
        #expect(spellings(["\(nfc).txt"], [("\(nfc).txt", one)]) == .apart)
        // Both spellings are there, and are two items: apart — unless another name shows that one spelling finds
        // what the other names.
        #expect(spellings(["\(nfd).txt", "\(nfc).txt"], [("\(nfd).txt", one), ("\(nfc).txt", other)]) == .apart)
        #expect(spellings(["\(nfd).txt", "\(nfc).txt", "\(nfd)-b.txt"],
                          [("\(nfd).txt", one), ("\(nfc).txt", other),
                           ("\(nfd)-b.txt", one), ("\(nfc)-b.txt", one)]) == .one)
        // Another identity under a spelling the folder doesn't list is the same item, numbered anew.
        #expect(spellings(["\(nfd).txt"], [("\(nfd).txt", one), ("\(nfc).txt", other)]) == .one)
        // Where the folder can't be listed that isn't known.
        #expect(spellings(["\(nfd).txt"], [("\(nfd).txt", one), ("\(nfc).txt", other)], listing: .some(nil)) == .untold)
        // Both spellings find the same item: one name.
        #expect(spellings(["\(nfd).txt"], [("\(nfd).txt", one), ("\(nfc).txt", one)]) == .one)
        // A name that isn't found under its own spelling tells nothing; the next one may.
        #expect(spellings(["\(nfd).txt"], []) == .untold)
        #expect(spellings(["\(nfd)-a.txt", "\(nfd)-b.txt"], [("\(nfd)-b.txt", one)]) == .apart)
        // Names with one spelling only: nothing to tell.
        #expect(spellings(["a.txt", "b"], [("a.txt", one)]) == .none)
        #expect(spellings([], []) == .none)

        // A failure other than "no such name" tells nothing either.
        let denied = FileSystemRepository.spellings(of: ["\(nfd).txt"], listing: { nil }) { name in
            if scalars(name) == scalars("\(nfd).txt") { return one }
            errno = EPERM
            return nil
        }
        #expect(denied == .untold)

        // Only a few names are looked at.
        var looked = 0
        let many = (0..<50).map { "\(nfd)-\($0).txt" }
        let told = FileSystemRepository.spellings(of: many, listing: { many }) { _ in
            looked += 1
            errno = ENOENT
            return nil
        }
        #expect(told == .untold)
        #expect(looked == 4)
    }

    /// What the type says and what the names say, together: APFS is never looked into, nor a kind that decides the
    /// form itself. On any other the names say whether the two spellings are two names — and where they are one, or
    /// nothing could be told, a rename isn't safe.
    @Test func whereTheTypeLeavesItOpenTheNamesSay() {
        typealias Spellings = FileSystemRepository.Spellings
        func keeping(_ type: String, _ spellings: Spellings) -> NameKeeping {
            FileSystemRepository.nameKeeping(volumeType: type) { spellings }
        }
        var asked = false
        #expect(FileSystemRepository.nameKeeping(volumeType: "apfs") { asked = true; return .apart } == .asWritten)
        #expect(FileSystemRepository.nameKeeping(volumeType: "exfat") { asked = true; return .apart } == .composed)
        #expect(FileSystemRepository.nameKeeping(volumeType: "hfs") { asked = true; return .apart } == .decomposed)
        #expect(!asked)

        for type in ["nfs", "ntfs", "ufsd_NTFS", "macfuse", "fuse-t", "webdav", "afpfs", ""] {
            #expect(keeping(type, .apart) == .spellingsApart)
            #expect(keeping(type, .one) == .unsafeToRename)
            #expect(keeping(type, .untold) == .unsafeToRename)
            #expect(keeping(type, .none) == .asWritten)              // nothing to convert, nothing to say
        }
    }

    /// A repository on a volume of a kind that wasn't measured, whose exclusive rename says "done" and replaces
    /// whatever was there — a driver that takes the flag and ignores it.
    private var onAnUnmeasuredVolumeThatIgnoresExclusivity: FileSystemRepository {
        FileSystemRepository(renameExclusively: { Darwin.rename($0, $1) }, volume: { _, _ in .init(type: "somefs") })
    }

    /// On a volume of a kind that wasn't measured the exclusive rename's word isn't taken alone: the destination is
    /// looked at first, and another file there stays — even where the volume would have replaced it and said "done".
    @Test func onAVolumeNobodyMeasuredAnotherFileStaysWhateverTheVolumeSays() throws {
        let folder = try TemporaryFolder()
        let source = folder.file("a.txt", contents: Data("a".utf8))
        let other = folder.file("b.txt", contents: Data("b".utf8))

        #expect {
            try onAnUnmeasuredVolumeThatIgnoresExclusivity.rename("a.txt", in: folder.url, to: "b.txt")
        } throws: { error in
            (error as? FileFailure)?.cause == .nameIsTaken
        }
        #expect(try Data(contentsOf: source) == Data("a".utf8))
        #expect(try Data(contentsOf: other) == Data("b".utf8))

        // On a measured kind the same volume is taken at its word — the look is the unmeasured kind's alone.
        let trusting = FileSystemRepository(renameExclusively: { Darwin.rename($0, $1) }, volume: { _, _ in .init(type: "apfs") })
        try trusting.rename("a.txt", in: folder.url, to: "b.txt")
        #expect(try Data(contentsOf: other) == Data("a".utf8))
    }

    /// There the same name in its other form is the item itself, which the volume might lose: nothing is asked of it,
    /// though its exclusive rename would say "done". A free name is free, and is taken.
    @Test func onAVolumeNobodyMeasuredAnItemIsNeverRenamedOntoItself() throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        let repository = onAnUnmeasuredVolumeThatIgnoresExclusivity

        #expect {
            try repository.rename("\(nfd).txt", in: folder.url, to: "\(nfc).txt")
        } throws: { error in
            (error as? FileFailure)?.cause == .mayLoseItem
        }
        let listed = try FileSystemRepository().rawEntries(inDirectory: folder.url)
        #expect(listed.map { Array($0.rawName.unicodeScalars) } == [Array("\(nfd).txt".unicodeScalars)])

        try repository.rename("\(nfd).txt", in: folder.url, to: "c.txt")
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("c.txt")) == Data("x".utf8))
    }

    /// "Exists", where nothing is found: the volume sees something the look can't, and isn't asked again without the
    /// guard.
    @Test func aNameTheVolumeCallsTakenIsNotTakenOver() throws {
        let folder = try TemporaryFolder()
        _ = folder.file("a.txt", contents: Data("a".utf8))
        for type in ["apfs", "somefs"] {
            let repository = FileSystemRepository(renameExclusively: { _, _ in errno = EEXIST; return -1 },
                                                  volume: { _, _ in .init(type: type) })
            #expect {
                try repository.rename("a.txt", in: folder.url, to: "free.txt")
            } throws: { error in
                (error as? FileFailure)?.cause == .nameIsTaken
            }
        }
        #expect(try FileSystemRepository().rawEntries(inDirectory: folder.url).map(\.rawName) == ["a.txt"])
    }

    // MARK: - An item and its own name's other spelling

    /// Where an item was seen to stay through a rename to its own name's other spelling, and where it wasn't: macOS
    /// 14's FAT and exFAT modules remove it and answer success, and go by the names the kernel's and macOS 27's go by.
    @Test func whereARenameToTheOtherSpellingIsAskedFor() {
        typealias Volume = FileSystemRepository.Volume
        func ownSpelling(_ type: String, _ fsKitModuleOf: Int? = nil) -> FileSystemRepository.OwnSpelling {
            FileSystemRepository.ownSpelling(on: Volume(type: type, fsKitModuleOf: fsKitModuleOf))
        }
        for type in ["apfs", "hfs", "udf"] {
            #expect(ownSpelling(type) == .keepsItem)
        }
        for type in ["exfat", "msdos"] {
            #expect(ownSpelling(type) == .needsNoRename)
            #expect(ownSpelling(type, 14) == .needsNoRename)
            #expect(ownSpelling(type, 15) == .needsNoRename)
            #expect(ownSpelling(type, 26) == .needsNoRename)
            #expect(ownSpelling(type, 27) == .keepsItem)
            #expect(ownSpelling(type, 28) == .keepsItem)
        }
        #expect(ownSpelling("smbfs") == .needsNoRename)
        #expect(FileSystemRepository.ownSpelling(on: Volume(type: "smbfs", isMacDiskShare: true)) == .keepsItem)
        for type in ["nfs", "webdav", "ufsd_NTFS", "macfuse", "ntfs", ""] {
            #expect(ownSpelling(type) == .mayLoseItem)
        }
    }

    /// A share is another Mac's own disk by what it says of itself — and not for a disk connected inside it, which
    /// says nothing of its own.
    @Test func aShareOfAnotherMacsDiskIsToldByWhatItOffers() {
        let copies = UInt32(VOL_CAP_INT_COPYFILE), lasting = UInt32(VOL_CAP_FMT_PERSISTENTOBJECTIDS)
        func shares(_ interfaces: UInt32, _ formats: UInt32, _ folder: String = "/mnt/share/box") -> Bool {
            FileSystemRepository.Volume.sharesMacDisk(interfaces: interfaces, formats: formats, folder: folder,
                                                      mountPoint: "/mnt/share")
        }
        #expect(shares(copies, lasting))
        #expect(shares(copies, lasting, "/mnt/share"))
        #expect(!shares(copies, 0))                                    // an exFAT disk a Mac shares
        #expect(!shares(0, lasting))                                   // another server
        #expect(!shares(copies, lasting, "/mnt/share/" + "Volumes/USB/box"))
        #expect(!FileSystemRepository.Volume(ofFolder: "/", item: "/Users").isMacDiskShare)
    }

    /// A volume that is asked for every name composed has the item under its composed name already: composing it asks
    /// nothing of the volume — neither rename — and the item stays as it is. An item that isn't found is missing, as
    /// anywhere, and another name is a rename as anywhere.
    @Test(arguments: [("exfat", 14), ("msdos", 14), ("exfat", 26), ("msdos", 15), ("exfat", nil), ("msdos", nil), ("smbfs", nil)] as [(String, Int?)])
    func whereEveryNameIsAskedForComposedTheItemIsLeftAlone(type: String, fsKitModuleOf: Int?) throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        let repository = FileSystemRepository(renameExclusively: { _, _ in
            Issue.record("a rename was asked for")
            return 0
        }, volume: { _, _ in .init(type: type, fsKitModuleOf: fsKitModuleOf) })

        try repository.rename("\(nfd).txt", in: folder.url, to: "\(nfc).txt")
        // This folder's own volume keeps names as written: the name shows whether anything was renamed.
        let listed = try repository.rawEntries(inDirectory: folder.url)
        #expect(listed.map { Array($0.rawName.unicodeScalars) } == [Array("\(nfd).txt".unicodeScalars)])

        #expect {
            try repository.rename("없음.txt".decomposedStringWithCanonicalMapping, in: folder.url, to: "없음.txt")
        } throws: { error in
            let failure = error as? FileFailure
            return failure?.code == Int(ENOENT) && failure?.cause == .notFound
        }

        let renaming = FileSystemRepository(renameExclusively: { _, _ in errno = ENOTSUP; return -1 },
                                            volume: { _, _ in .init(type: type, fsKitModuleOf: fsKitModuleOf) })
        try renaming.rename("\(nfd).txt", in: folder.url, to: "other.txt")
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("other.txt")) == Data("x".utf8))
    }

    /// What the folder lists and the volume doesn't find is a name another device stored decomposed: nothing is
    /// renamed, and the failure says which it is. What the folder doesn't list either is missing, as anywhere, and
    /// what couldn't be looked at fails with what the system said.
    @Test func aNameTheVolumeListsAndDoesNotFindIsOutOfReach() throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        func repository(finding answer: FileSystemRepository.Reach) -> FileSystemRepository {
            FileSystemRepository(renameExclusively: { _, _ in
                Issue.record("a rename was asked for")
                return 0
            }, volume: { _, _ in .init(type: "smbfs") }, reach: { _ in answer })
        }
        func composing(_ name: String, finding answer: FileSystemRepository.Reach) -> FileFailure? {
            do {
                try repository(finding: answer).rename(name.decomposedStringWithCanonicalMapping, in: folder.url,
                                                       to: name.precomposedStringWithCanonicalMapping)
                return nil
            } catch {
                return error
            }
        }

        let outOfReach = composing("\(nfc).txt", finding: .notFound(isFolder: false))
        #expect(outOfReach?.code == Int(ENOENT) && outOfReach?.cause == .nameOutOfReach)
        #expect(composing("없음.txt", finding: .notFound(isFolder: false))?.cause == .notFound)
        let unreadable = composing("\(nfc).txt", finding: .unreadable(EIO))
        #expect(unreadable?.code == Int(EIO) && unreadable?.cause == .deviceError)
        #expect(composing("\(nfc).txt", finding: .found) == nil)
        let listed = try FileSystemRepository().rawEntries(inDirectory: folder.url)
        #expect(listed.map { Array($0.rawName.unicodeScalars) } == [Array("\(nfd).txt".unicodeScalars)])
    }

    /// The same where the rename is asked for and the volume doesn't find the item — to its own other spelling or to
    /// another name. Where names are kept as written, an item that isn't found is missing.
    @Test(arguments: [("msdos", 27, true), ("exfat", 27, true), ("udf", nil, true), ("apfs", nil, false), ("nfs", nil, false)]
          as [(String, Int?, Bool)])
    func aRenameOfANameTheVolumeDoesNotFind(type: String, fsKitModuleOf: Int?, isOutOfReach: Bool) throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        _ = folder.file("plain.txt", contents: Data("x".utf8))
        let repository = FileSystemRepository(renameExclusively: { _, _ in errno = ENOENT; return -1 },
                                              volume: { _, _ in .init(type: type, fsKitModuleOf: fsKitModuleOf) })
        func cause(renaming name: String, to newName: String) -> FileFailure.Cause? {
            do {
                try repository.rename(name, in: folder.url, to: newName)
                return nil
            } catch {
                return error.cause
            }
        }
        let expected: FileFailure.Cause = isOutOfReach ? .nameOutOfReach : .notFound
        #expect(cause(renaming: "\(nfd).txt", to: "other.txt") == expected)
        if type != "nfs" { #expect(cause(renaming: "\(nfd).txt", to: "\(nfc).txt") == expected) }
        // A name with one spelling has nothing stored another way.
        #expect(cause(renaming: "plain.txt", to: "other.txt") == .notFound)
    }

    /// A folder the volume didn't find isn't asked for again for some seconds — asked again at once, a share answers
    /// that it is there. The seconds count from when the volume was asked. A file is asked for every time.
    @Test func aFolderThatWasNotFoundIsNotAskedForAgainAtOnce() throws {
        let folder = try TemporaryFolder()
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent(nfd), withIntermediateDirectories: false)
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        let asked = OSAllocatedUnfairLock(initialState: [String]())
        let seconds = OSAllocatedUnfairLock(initialState: UInt64(100))
        let repository = FileSystemRepository(renameExclusively: { _, _ in 0 }, volume: { _, _ in .init(type: "smbfs") },
                                              reach: { path in
            // The first time the truth, and from then on that it is there.
            let isFirst = asked.withLock { asked in
                defer { asked.append(path) }
                return !asked.contains(path)
            }
            return isFirst ? .notFound(isFolder: !path.hasSuffix(".txt")) : .found
        }, uptime: { seconds.withLock { $0 * NSEC_PER_SEC } })
        func cause(composing name: String) -> FileFailure.Cause? {
            do {
                try repository.rename(name.decomposedStringWithCanonicalMapping, in: folder.url, to: name)
                return nil
            } catch {
                return error.cause
            }
        }
        func timesAsked(_ name: String) -> Int {
            asked.withLock { asked in asked.count { $0.hasSuffix("/" + name.decomposedStringWithCanonicalMapping) } }
        }

        #expect(cause(composing: nfc) == .nameOutOfReach)
        seconds.withLock { $0 += 2 }
        #expect(cause(composing: nfc) == .nameOutOfReach)
        seconds.withLock { $0 += 7 }
        #expect(cause(composing: nfc) == .nameOutOfReach)
        #expect(timesAsked(nfc) == 1)
        seconds.withLock { $0 += 2 }
        #expect(cause(composing: nfc) == nil)
        #expect(timesAsked(nfc) == 2)

        #expect(cause(composing: "\(nfc).txt") == .nameOutOfReach)
        #expect(cause(composing: "\(nfc).txt") == nil)
        #expect(timesAsked("\(nfc).txt") == 2)
    }

    /// What is there is found whatever it is — a file nobody may read, a closed folder, a link to nothing, a pipe with
    /// nobody at its other end — and what isn't there isn't.
    @Test func whatIsThereIsFoundWhateverItIs() throws {
        let folder = try TemporaryFolder()
        let path = folder.url.path
        _ = folder.file("locked.txt", contents: Data("x".utf8))
        _ = folder.file("empty.txt")
        #expect(chmod(path + "/locked.txt", 0) == 0)
        #expect(mkdir(path + "/open", 0o700) == 0 && mkdir(path + "/closed", 0) == 0)
        defer { chmod(path + "/closed", 0o700) }
        #expect(symlink("nowhere", path + "/link") == 0)
        #expect(mkfifo(path + "/pipe", 0o600) == 0)

        for name in ["locked.txt", "empty.txt", "open", "closed", "link", "pipe"] {
            #expect(FileSystemRepository.reach(path + "/" + name) == .found, "\(name)")
        }
        #expect(FileSystemRepository.reach(path + "/none") == .notFound(isFolder: false))
        #expect(FileSystemRepository.reach(path + "/none/deeper") == .notFound(isFolder: false))
        #expect(FileSystemRepository.reach(path + "/empty.txt/deeper") == .unreadable(ENOTDIR))
    }

    /// On a volume not known to keep the item, a rename that would name the item itself is not asked for: the item
    /// stays as it was, and the failure says why. A free name is still taken, and another item's still refused.
    @Test(arguments: [("somefs", nil), ("nfs", nil), ("fuse-t", nil), ("webdav", nil)] as [(String, Int?)])
    func whereTheItemMightBeLostItIsLeftAlone(type: String, fsKitModuleOf: Int?) throws {
        let folder = try TemporaryFolder()
        _ = folder.file("\(nfd).txt", contents: Data("x".utf8))
        _ = folder.file("b.txt", contents: Data("b".utf8))
        for code in [ENOTSUP, EEXIST] {
            let repository = FileSystemRepository(renameExclusively: { _, _ in errno = code; return -1 },
                                                  volume: { _, _ in .init(type: type, fsKitModuleOf: fsKitModuleOf) })
            #expect {
                try repository.rename("\(nfd).txt", in: folder.url, to: "\(nfc).txt")
            } throws: { error in
                let failure = error as? FileFailure
                return failure?.cause == .mayLoseItem
            }
            #expect {
                try repository.rename("b.txt", in: folder.url, to: "\(nfc).txt")
            } throws: { error in
                (error as? FileFailure)?.cause == .nameIsTaken
            }
        }
        let names = try FileSystemRepository().rawEntries(inDirectory: folder.url).map { Array($0.rawName.unicodeScalars) }
        #expect(Set(names) == [Array("\(nfd).txt".unicodeScalars), Array("b.txt".unicodeScalars)])

        let repository = FileSystemRepository(renameExclusively: { _, _ in errno = ENOTSUP; return -1 },
                                              volume: { _, _ in .init(type: type, fsKitModuleOf: fsKitModuleOf) })
        try repository.rename("\(nfd).txt", in: folder.url, to: "c.txt")
        #expect(try Data(contentsOf: folder.url.appendingPathComponent("c.txt")) == Data("x".utf8))
    }

    /// The temporary folder's volume — a Mac's own — keeps names as written, whichever way an entry is read.
    @Test func aMacVolumeKeepsNamesAsWritten() throws {
        let folder = try TemporaryFolder()
        let file = folder.file("\(nfd).txt")
        let repository = FileSystemRepository()

        #expect(try repository.rawEntry(at: file).nameKeeping == .asWritten)
        #expect(try repository.rawEntry(at: folder.url).nameKeeping == .asWritten)
        #expect(try repository.rawEntries(inDirectory: folder.url).allSatisfy { $0.nameKeeping == .asWritten })
    }

    /// The failure as a value — the POSIX domain and code, and the C library's words for the code as the system's.
    @Test func aFailureIsThePOSIXError() throws {
        let folder = try TemporaryFolder()

        #expect {
            try FileSystemRepository().rename("missing.txt", in: folder.url, to: "other.txt")
        } throws: { error in
            let failure = error as? FileFailure
            return failure?.domain == NSPOSIXErrorDomain && failure?.code == Int(ENOENT)
                && failure?.systemText == String(cString: strerror(ENOENT))
        }
    }
}
