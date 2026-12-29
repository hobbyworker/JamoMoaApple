import Darwin
import Domain
import Foundation
import zlib

/// ``ArchiveWriting`` as a zip file. Every name is written as it is given and marked as UTF-8 (general-purpose bit 11)
/// — the mark macOS's own zips lack, without which Windows reads the names in the system's old code page.
///
/// A file is read in pieces, never whole, and compressed (deflate) unless that wouldn't make it smaller — pictures, video
/// and other archives go in as they are, which is much faster. Zip64 records are added when a size, an offset or the
/// number of entries outgrows its field.
///
/// The archive is written in a folder of its own on the same volume and renamed into place once it is whole — and the
/// volume has all of it (``WrittenFile``). Where a file that is moved keeps a mark of the app's
/// (``DownloadMark/staysOnMovedItems(inFolderOf:)``) it is written in its place instead, and one that is to replace a
/// file is copied there once it is whole.
///
/// Its name is composed, like the names in it — but where the volume takes the two spellings of a name for two names, it
/// is the one handed over: that is the name the user was asked about, should there be a file to replace, and the one
/// this Mac finds the archive by.
public nonisolated struct ZipArchiveWriter: ArchiveWriting {
    /// The zone a zip's times are told in — they are local times, with no zone of their own.
    private let timeZone: TimeZone
    /// Whether an archive is to be made in its place, for a file that is moved there keeps a mark.
    private let isMadeInPlace: @Sendable (URL) -> Bool
    /// The folders the archives under way are written in, and those that are written in their place.
    private let unfinished = UnfinishedItems()

    public init(timeZone: TimeZone) {
        self.init(timeZone: timeZone, isMadeInPlace: DownloadMark.staysOnMovedItems)
    }

    init(timeZone: TimeZone, isMadeInPlace: @escaping @Sendable (URL) -> Bool) {
        self.timeZone = timeZone
        self.isMadeInPlace = isMadeInPlace
    }

    public var fileExtension: String { "zip" }

    private var isToStop: Bool { Task.isCancelled || unfinished.hasEnded }

    public func write(_ entries: [ArchiveEntry], to url: URL,
                      onProgress: @escaping (Double) -> Void) throws(ArchiveFailure) {
        let sources = try entries.map { entry throws(ArchiveFailure) in
            if isToStop { throw .cancelled }
            return try Source(entry)
        }

        let folder = url.deletingLastPathComponent()
        let progress = ReadingProgress(total: sources.reduce(0) { $0 + $1.size }, report: onProgress)
        if isMadeInPlace(url) {
            let path = try writeInPlace(sources, to: url, progress: progress)
            try? sources.lazy.compactMap { DownloadMark(of: $0.path) }.first?.putBack(at: path)
            return
        }
        let name = try writeAndMove(sources, to: url, progress: progress)
        // One that replaces a file keeps that file's spelling of the name — composed now, if it has to be. The archive
        // is whole either way.
        let fileSystem = FileSystemRepository()
        if let onDisk = try? fileSystem.rawEntry(at: url).rawName, !onDisk.utf8.elementsEqual(name.utf8) {
            try? fileSystem.rename(onDisk, in: folder, to: name)
        }
        // An archive with a download in it is as much from elsewhere: what is unpacked from it on a Mac is checked too.
        // The archive is whole without the mark, so one that can't be put on it is no failure.
        try? sources.lazy.compactMap { DownloadMark(of: $0.path) }.first?.putBack(at: folder.path + "/" + name)
    }

    public func abandonArchives() {
        unfinished.end()
    }

    /// Writes the archive in a folder of its own and moves it into its place, under the name this returns.
    private func writeAndMove(_ sources: [Source], to url: URL,
                              progress: ReadingProgress) throws(ArchiveFailure) -> String {
        let givenName = url.lastPathComponent
        let composedName = NameForm.composed(givenName)
        return try inWorkFolder(for: url, fileName: composedName) { folder, workPath throws(ArchiveFailure) in
            try writeArchive(of: sources, to: try OutputFile(path: workPath), at: workPath, progress: progress)

            // POSIX, not `FileManager`, which would decompose the archive's own name.
            var info = stat()
            let findsEitherSpelling = lstat(folder.path + "/" + NameForm.decomposed(givenName), &info) == 0
            let name = findsEitherSpelling ? composedName : givenName
            if isToStop { throw .cancelled }
            guard rename(workPath, Self.path(of: name, besides: url)) == 0 else { throw Self.unwritable() }
            return name
        }
    }

    /// Writes the archive where it is to be, and returns the path it is at. One that is to replace a file is written in
    /// a folder of its own first and copied there once it is whole.
    ///
    /// The path is the decomposed one, which such a volume finds the file by as well — it stores the name composed,
    /// whichever it is given. macOS 14 has two files in mind for one that is asked for under both spellings, and one of
    /// them is still there when the other is gone: what is done to it then is written over what has taken its place on
    /// the disk. Foundation and the Finder ask for the decomposed one.
    private func writeInPlace(_ sources: [Source], to url: URL,
                              progress: ReadingProgress) throws(ArchiveFailure) -> String {
        var info = stat()
        let name = url.lastPathComponent
        let decomposed = Self.path(of: NameForm.decomposed(name), besides: url)
        let isFound = lstat(decomposed, &info) == 0
        let path = isFound || errno != ENAMETOOLONG ? decomposed : Self.path(of: NameForm.composed(name), besides: url)

        if isFound || lstat(path, &info) == 0 {
            try inWorkFolder(for: url, fileName: "new") { _, workPath throws(ArchiveFailure) in
                try writeArchive(of: sources, to: try OutputFile(path: workPath), at: workPath, progress: progress)
                if isToStop { throw .cancelled }
                // The copy takes room for two, and time. Where it can't be done the archive is moved after all.
                guard copy(workPath, over: path) || rename(workPath, path) == 0 else { throw Self.unwritable() }
            }
            return path
        }
        guard unfinished.begin(url) else { throw .cancelled }
        defer { unfinished.finish(url) }
        // Not made is not to be taken away: somebody else's file may be there by now.
        let output = try OutputFile(path: path)
        do throws(ArchiveFailure) {
            try writeArchive(of: sources, to: output, at: path, progress: progress)
            if isToStop { throw .cancelled }
        } catch {
            unlink(path)
            throw error
        }
        return path
    }

    /// Hands `body` a new folder on the volume `url` is on and the path of a file to make in it, and takes both away.
    private func inWorkFolder<Result>(
        for url: URL, fileName: String, _ body: (URL, String) throws(ArchiveFailure) -> Result
    ) throws(ArchiveFailure) -> Result {
        let folder: URL
        do {
            folder = try WrittenFile.workFolder(for: url)
        } catch {
            throw .unwritable(error)
        }
        let path = folder.path + "/" + fileName
        defer {
            UnfinishedItems.remove(folder, made: [path])
            unfinished.finish(folder)
        }
        guard unfinished.begin(folder) else { throw .cancelled }
        return try body(folder, path)
    }

    /// Replaces the file at `path` with a copy of the finished archive at `source`. `false` when there is no room for
    /// that — nothing has changed then — or it didn't come to its end: nothing is at `path` then. The archive is still
    /// whole where it was written either way.
    ///
    /// ExFAT takes a file away only by the spelling it was made with while the disk stays attached: one another app
    /// made under the composed name is found under either, and isn't there to `unlink` under the decomposed one.
    func copy(_ source: String, over path: String) -> Bool {
        var archive = stat(), volume = statfs()
        guard lstat(source, &archive) == 0, statfs(source, &volume) == 0,
              UInt64(archive.st_size) < volume.f_bavail * UInt64(volume.f_bsize) else { return false }
        let input = open(source, O_RDONLY | O_CLOEXEC)
        guard input >= 0 else { return false }
        defer { Darwin.close(input) }
        guard unlink(path) == 0 || unlink(NameForm.composed(path)) == 0,
              var output = try? OutputFile(path: path) else { return false }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        do {
            while true {
                let count = Darwin.read(input, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                if count == 0 { break }
                guard count > 0, !isToStop else { throw ArchiveFailure.cancelled }
                try output.write(buffer[..<count])
            }
            try output.close(at: path)
            return true
        } catch {
            unlink(path)
            return false
        }
    }

    /// The path of `name` in the folder of `url`.
    private static func path(of name: String, besides url: URL) -> String {
        SystemPath.reaching(url.deletingLastPathComponent().path, room: Int(NAME_MAX)) + "/" + name
    }

    /// Writes the archive to `output`, the file at `path`, and closes it.
    private func writeArchive(of sources: [Source], to output: consuming OutputFile, at path: String,
                              progress: ReadingProgress) throws(ArchiveFailure) {
        var output = output
        var progress = progress
        var directory = [UInt8]()
        var bench = try Workbench()
        for source in sources {
            if isToStop { throw .cancelled }
            let record = try write(source, to: &output, with: &bench, progress: &progress)
            directory += record.centralHeader
        }
        let directoryOffset = output.position
        try output.write(directory)
        try output.write(ZipRecord.end(count: UInt64(sources.count), directoryOffset: directoryOffset,
                                       directorySize: UInt64(directory.count)))
        try output.close(at: path)
    }

    // MARK: - One entry

    /// Writes one entry — its header and its data — and returns the record the directory at the end repeats.
    private func write(_ source: Source, to output: inout OutputFile, with bench: inout Workbench,
                       progress: inout ReadingProgress) throws(ArchiveFailure) -> ZipRecord {
        var record = ZipRecord(name: source.entry.path + (source.kind == .folder ? "/" : ""),
                               mode: source.mode, isFolder: source.kind == .folder,
                               stamp: DOSTimestamp(source.modified, in: timeZone), offset: output.position)
        switch source.kind {
        case .folder:
            try output.write(record.localHeader)
        case .link:
            let target = try source.linkTarget()
            record.crc = CRC.update(0, target[...])
            record.size = UInt64(target.count)
            record.compressedSize = record.size
            try output.write(record.localHeader)
            try output.write(target)
        case .file:
            try writeFile(source, record: &record, to: &output, with: &bench, progress: &progress)
        }
        return record
    }

    /// A file's data is read once, so its sizes and checksum are known only after it: the header goes in first and is
    /// written again over itself.
    private func writeFile(_ source: Source, record: inout ZipRecord, to output: inout OutputFile,
                           with bench: inout Workbench, progress: inout ReadingProgress) throws(ArchiveFailure) {
        let input = try InputFile(source)
        defer { input.close() }

        var count = try input.read(into: &bench.buffer)
        record.isDeflated = count > 0 && bench.shrinks(count)
        // Room for the 64-bit sizes has to be made now. Deflate can make data a little larger, never by this much.
        record.reservesZip64 = UInt64(source.size) >= ZipRecord.zip64Threshold
        try output.write(record.localHeader)

        let dataStart = output.position
        let deflater = record.isDeflated ? bench.deflater : nil
        deflater?.startOver()
        while count > 0 {
            if isToStop { throw .cancelled }
            record.crc = CRC.update(record.crc, bench.buffer[..<count])
            record.size += UInt64(count)
            if let deflater {
                try deflater.deflate(bench.buffer[..<count], isLast: false) { piece throws(ArchiveFailure) in
                    try output.write(piece)
                }
            } else {
                try output.write(bench.buffer[..<count])
            }
            progress.advance(by: count)
            count = try input.read(into: &bench.buffer)
        }
        if let deflater {
            try deflater.deflate([], isLast: true) { piece throws(ArchiveFailure) in try output.write(piece) }
        }
        record.compressedSize = output.position - dataStart
        guard record.reservesZip64 || max(record.size, record.compressedSize) < UInt64(UInt32.max) else {
            // It grew past what its header has room for while it was read.
            throw source.unreadable(EBUSY)
        }
        try output.rewrite(record.localHeader, at: record.offset)
    }

    fileprivate static func unwritable(_ code: Int32 = errno) -> ArchiveFailure {
        .unwritable(FileFailure(posixCode: code))
    }
}

// MARK: - Progress

/// Tells how far the reading is, once for each whole percent.
private nonisolated struct ReadingProgress {
    private let total: Int64
    private let report: (Double) -> Void
    private var done: Int64 = 0
    private var reported: Int64 = 0

    init(total: Int64, report: @escaping (Double) -> Void) {
        self.total = total
        self.report = report
    }

    mutating func advance(by count: Int) {
        done += Int64(count)
        guard total > 0 else { return }
        // A file that grows while it is read can pass the total.
        let percent = min(100, done * 100 / total)
        guard percent > reported else { return }
        reported = percent
        report(Double(percent) / 100)
    }
}

// MARK: - Reading

/// What an entry is on disk, read once before anything is written.
private nonisolated struct Source {
    enum Kind { case file, folder, link }

    let entry: ArchiveEntry
    /// Where the item is read — its place, as the system takes it (``SystemPath``).
    let path: String
    let kind: Kind
    /// Type and permission bits, as the file system has them.
    let mode: mode_t
    let modified: Date
    /// A file's bytes; 0 for anything else.
    let size: Int64

    init(_ entry: ArchiveEntry) throws(ArchiveFailure) {
        self.entry = entry
        path = SystemPath.reaching(entry.source.path)
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw .unreadable(path: entry.source.path, FileFailure(posixCode: errno))
        }
        kind = switch info.st_mode & S_IFMT {
        case S_IFREG: .file
        case S_IFDIR: .folder
        case S_IFLNK: .link
        // A socket, a pipe or a device has no contents to send: an entry that is one by now can't be written, and an
        // archive isn't made without something it was to hold.
        default: throw .unreadable(path: entry.source.path, FileFailure(posixCode: ENOTSUP))
        }
        mode = info.st_mode
        modified = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
        size = kind == .file ? info.st_size : 0
    }

    func linkTarget() throws(ArchiveFailure) -> [UInt8] {
        var target = [UInt8](repeating: 0, count: Int(PATH_MAX))
        let count = target.withUnsafeMutableBytes { bytes in
            readlink(path, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), bytes.count)
        }
        guard count >= 0 else { throw unreadable(errno) }
        return Array(target[..<count])
    }

    func unreadable(_ code: Int32) -> ArchiveFailure {
        .unreadable(path: entry.source.path, FileFailure(posixCode: code))
    }
}

/// A file being read from its start to its end.
private nonisolated struct InputFile {
    private let source: Source
    private let descriptor: Int32

    init(_ source: Source) throws(ArchiveFailure) {
        self.source = source
        descriptor = open(source.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw source.unreadable(errno) }
    }

    /// Fills `buffer` as far as the file goes; 0 at its end.
    func read(into buffer: inout [UInt8]) throws(ArchiveFailure) -> Int {
        var filled = 0
        while filled < buffer.count {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(descriptor, bytes.baseAddress! + filled, bytes.count - filled)
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw source.unreadable(errno)
            }
            if count == 0 { break }
            filled += count
        }
        return filled
    }

    func close() {
        _ = Darwin.close(descriptor)
    }
}

// MARK: - Writing

/// The archive being written. Closed when it goes, if it wasn't before.
private nonisolated struct OutputFile: ~Copyable {
    private let descriptor: Int32
    private(set) var position: UInt64 = 0

    init(path: String) throws(ArchiveFailure) {
        descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw ZipArchiveWriter.unwritable() }
    }

    deinit {
        _ = Darwin.close(descriptor)
    }

    /// Closes the file, which is at `path`. That some of it isn't stored may be told only here.
    consuming func close(at path: String) throws(ArchiveFailure) {
        let code = WrittenFile.close(descriptor, at: path, length: Int64(position))
        discard self
        if let code { throw ZipArchiveWriter.unwritable(code) }
    }

    mutating func write(_ bytes: [UInt8]) throws(ArchiveFailure) {
        try write(bytes[...])
    }

    mutating func write(_ bytes: ArraySlice<UInt8>) throws(ArchiveFailure) {
        try put(bytes, at: position)
        position += UInt64(bytes.count)
    }

    /// Writes `bytes` over what is at `offset`; the position stays at the end.
    func rewrite(_ bytes: [UInt8], at offset: UInt64) throws(ArchiveFailure) {
        try put(bytes[...], at: offset)
    }

    private func put(_ bytes: ArraySlice<UInt8>, at offset: UInt64) throws(ArchiveFailure) {
        var written = 0
        while written < bytes.count {
            let count = bytes.withUnsafeBytes { bytes in
                pwrite(descriptor, bytes.baseAddress! + written, bytes.count - written, off_t(offset) + off_t(written))
            }
            if count < 0 {
                if errno == EINTR { continue }
                throw ZipArchiveWriter.unwritable()
            }
            written += count
        }
    }
}

// MARK: - Compression

private nonisolated enum CRC {
    static func update(_ crc: UInt32, _ bytes: ArraySlice<UInt8>) -> UInt32 {
        bytes.withUnsafeBufferPointer { bytes in
            // zlib reads a null pointer as a request for the starting value.
            guard let start = bytes.baseAddress else { return crc }
            return UInt32(crc32(uLong(crc), start, uInt(bytes.count)))
        }
    }
}

/// What every file goes through, made once — a folder can hold tens of thousands of small ones.
private nonisolated struct Workbench {
    /// A piece of the file being read.
    var buffer = [UInt8](repeating: 0, count: 256 * 1024)
    let deflater: Deflater
    private let trial: Deflater

    init() throws(ArchiveFailure) {
        deflater = try Deflater(level: Z_DEFAULT_COMPRESSION)
        trial = try Deflater(level: Z_BEST_SPEED)
    }

    /// Whether compressing is worth it for a file that starts with the first `count` bytes in ``buffer`` — a quick try
    /// on those alone.
    func shrinks(_ count: Int) -> Bool {
        var size = 0
        trial.startOver()
        trial.deflate(buffer[..<count], isLast: true) { piece in size += piece.count }
        return size < count - count / 32
    }
}

/// Raw deflate, the form a zip holds.
private nonisolated final class Deflater {
    private var stream = z_stream()
    private var output = [UInt8](repeating: 0, count: 256 * 1024)

    init(level: Int32) throws(ArchiveFailure) {
        // Negative window bits: no zlib header or checksum around the data.
        let status = deflateInit2_(&stream, level, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION,
                                   Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw ZipArchiveWriter.unwritable(ENOMEM) }
    }

    deinit {
        deflateEnd(&stream)
    }

    /// Ready for another file's data.
    func startOver() {
        deflateReset(&stream)
    }

    /// Compresses `input` and hands over what comes out, in pieces. `isLast` ends the data.
    func deflate<Failure: Error>(_ input: ArraySlice<UInt8>, isLast: Bool,
                                 _ consume: (ArraySlice<UInt8>) throws(Failure) -> Void) throws(Failure) {
        try input.withUnsafeBufferPointer { bytes throws(Failure) in
            stream.next_in = UnsafeMutablePointer(mutating: bytes.baseAddress)
            stream.avail_in = uInt(bytes.count)
            repeat {
                let produced = output.withUnsafeMutableBufferPointer { room in
                    stream.next_out = room.baseAddress
                    stream.avail_out = uInt(room.count)
                    _ = zlib.deflate(&stream, isLast ? Z_FINISH : Z_NO_FLUSH)
                    return room.count - Int(stream.avail_out)
                }
                try consume(output[..<produced])
            } while stream.avail_out == 0
        }
    }
}

// MARK: - The format

/// A moment as MS-DOS kept it: two-second steps, 1980 to 2107, in local time.
private nonisolated struct DOSTimestamp {
    let date: UInt16
    let time: UInt16

    init(_ moment: Date, in timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: moment)
        let year = parts.year ?? 1980
        guard (1980...2107).contains(year) else {
            // The nearest moment there is.
            date = year < 1980 ? 0x0021 : 0xFF9F
            time = year < 1980 ? 0 : 0xBF7D
            return
        }
        date = UInt16((year - 1980) << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1))
        time = UInt16((parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2)
    }
}

/// One entry as the zip's headers tell it.
private nonisolated struct ZipRecord {
    /// A file this large gets 64-bit sizes in its header — with some room under the 32-bit limit for one that grows a
    /// little while it is read.
    static let zip64Threshold: UInt64 = 0xF000_0000

    let name: [UInt8]
    let mode: mode_t
    let isFolder: Bool
    let stamp: DOSTimestamp
    let offset: UInt64
    var isDeflated = false
    var reservesZip64 = false
    var crc: UInt32 = 0
    var size: UInt64 = 0
    var compressedSize: UInt64 = 0

    init(name: String, mode: mode_t, isFolder: Bool, stamp: DOSTimestamp, offset: UInt64) {
        self.name = Array(name.utf8)
        self.mode = mode
        self.isFolder = isFolder
        self.stamp = stamp
        self.offset = offset
    }

    private static let max32 = UInt64(UInt32.max)
    private static let max16 = UInt64(UInt16.max)
    /// Folders and deflated data need version 2.0, Zip64 needs 4.5.
    private static let baseVersion: UInt16 = 20
    private static let zip64Version: UInt16 = 45
    /// Made on Unix — so an unpacker on a Unix-like system takes the permissions.
    private static let madeOnUnix: UInt16 = 3 << 8 | zip64Version
    /// General-purpose bit 11: the name is UTF-8.
    private static let utf8Flag: UInt16 = 1 << 11

    var localHeader: [UInt8] {
        var header = [UInt8]()
        header.append(littleEndian: 0x0403_4B50 as UInt32)
        header.append(littleEndian: reservesZip64 ? Self.zip64Version : Self.baseVersion)
        appendShared(to: &header, size: reservesZip64 ? Self.max32 : size,
                     compressedSize: reservesZip64 ? Self.max32 : compressedSize)
        let extra = reservesZip64 ? Self.zip64Field([size, compressedSize]) : [UInt8]()
        header.append(littleEndian: UInt16(name.count))
        header.append(littleEndian: UInt16(extra.count))
        return header + name + extra
    }

    var centralHeader: [UInt8] {
        let wideSizes = reservesZip64 || size >= Self.max32 || compressedSize >= Self.max32
        let wideOffset = offset >= Self.max32
        let extra = Self.zip64Field((wideSizes ? [size, compressedSize] : []) + (wideOffset ? [offset] : []))
        var header = [UInt8]()
        header.append(littleEndian: 0x0201_4B50 as UInt32)
        header.append(littleEndian: Self.madeOnUnix)
        header.append(littleEndian: extra.isEmpty ? Self.baseVersion : Self.zip64Version)
        appendShared(to: &header, size: wideSizes ? Self.max32 : size,
                     compressedSize: wideSizes ? Self.max32 : compressedSize)
        header.append(littleEndian: UInt16(name.count))
        header.append(littleEndian: UInt16(extra.count))
        header.append(littleEndian: 0 as UInt16)   // comment
        header.append(littleEndian: 0 as UInt16)   // disk
        header.append(littleEndian: 0 as UInt16)   // internal attributes
        // Unix's mode above, MS-DOS's directory bit below.
        header.append(littleEndian: UInt32(mode) << 16 | (isFolder ? 0x10 : 0))
        header.append(littleEndian: UInt32(min(offset, Self.max32)))
        return header + name + extra
    }

    /// What both headers have in the same order: flags, method, time, checksum and sizes.
    private func appendShared(to header: inout [UInt8], size: UInt64, compressedSize: UInt64) {
        header.append(littleEndian: Self.utf8Flag)
        header.append(littleEndian: (isDeflated ? 8 : 0) as UInt16)
        header.append(littleEndian: stamp.time)
        header.append(littleEndian: stamp.date)
        header.append(littleEndian: crc)
        header.append(littleEndian: UInt32(compressedSize))
        header.append(littleEndian: UInt32(size))
    }

    /// The extra field with what outgrew its 32 bits, in the format's order — nothing when nothing did.
    private static func zip64Field(_ values: [UInt64]) -> [UInt8] {
        guard !values.isEmpty else { return [UInt8]() }
        var field = [UInt8]()
        field.append(littleEndian: 0x0001 as UInt16)
        field.append(littleEndian: UInt16(values.count * 8))
        for value in values { field.append(littleEndian: value) }
        return field
    }

    /// The end of the archive, with Zip64's own end before it when a number outgrows its field.
    static func end(count: UInt64, directoryOffset: UInt64, directorySize: UInt64) -> [UInt8] {
        var end = [UInt8]()
        if count >= max16 || directoryOffset >= max32 || directorySize >= max32 {
            end.append(littleEndian: 0x0606_4B50 as UInt32)
            end.append(littleEndian: 44 as UInt64)
            end.append(littleEndian: madeOnUnix)
            end.append(littleEndian: zip64Version)
            end.append(littleEndian: 0 as UInt32)
            end.append(littleEndian: 0 as UInt32)
            end.append(littleEndian: count)
            end.append(littleEndian: count)
            end.append(littleEndian: directorySize)
            end.append(littleEndian: directoryOffset)
            end.append(littleEndian: 0x0706_4B50 as UInt32)
            end.append(littleEndian: 0 as UInt32)
            end.append(littleEndian: directoryOffset + directorySize)
            end.append(littleEndian: 1 as UInt32)
        }
        end.append(littleEndian: 0x0605_4B50 as UInt32)
        end.append(littleEndian: 0 as UInt16)
        end.append(littleEndian: 0 as UInt16)
        end.append(littleEndian: UInt16(min(count, max16)))
        end.append(littleEndian: UInt16(min(count, max16)))
        end.append(littleEndian: UInt32(min(directorySize, max32)))
        end.append(littleEndian: UInt32(min(directoryOffset, max32)))
        end.append(littleEndian: 0 as UInt16)
        return end
    }
}

private nonisolated extension [UInt8] {
    mutating func append(littleEndian value: some FixedWidthInteger) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
