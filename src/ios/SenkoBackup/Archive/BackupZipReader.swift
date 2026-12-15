import Foundation

/// Reads a PKZIP archive through its central directory.
///
/// Every offset and length comes from the file and is bounds-checked before
/// use; malformed input throws `BackupError.cannotReadPackage` and never traps
/// or allocates from an untrusted size. Methods 0 (stored) and 8 (deflate) and
/// ZIP64 are supported; multi-disk archives are not.
final class BackupZipReader {
    struct Entry: Equatable {
        let name: String
        let method: UInt16
        let flags: UInt16
        let crc32: UInt32
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let localHeaderOffset: UInt64

        var isDirectory: Bool { name.hasSuffix("/") || name.hasSuffix("\\") }
    }

    enum Problem: Error, Equatable {
        case notZip
        case truncated
        case malformed(String)
        case unsafePath(String)
        case unsupportedMethod(UInt16)
        case damaged(String)

        var message: String {
            switch self {
            case .notZip: return "not a ZIP archive"
            case .truncated: return "the archive is truncated"
            case .malformed(let detail): return "malformed archive (\(detail))"
            case .unsafePath(let name): return "unsafe entry path \(name)"
            case .unsupportedMethod(let method): return "unsupported compression method \(method)"
            case .damaged(let name): return "entry \(name) is damaged"
            }
        }
    }

    let url: URL
    let entries: [Entry]
    let fileSize: UInt64
    private let handle: FileHandle
    private static let chunk = 4 * 1024 * 1024

    init(url: URL) throws {
        self.url = url
        let opened: FileHandle
        do {
            opened = try FileHandle(forReadingFrom: url)
        } catch {
            throw BackupError.cannotReadPackage(error.localizedDescription)
        }
        do {
            let size = try opened.seekToEnd()
            entries = try Self.readDirectory(opened, fileSize: size)
            fileSize = size
            handle = opened
        } catch let problem as Problem {
            try? opened.close()
            throw BackupError.cannotReadPackage(problem.message)
        } catch {
            try? opened.close()
            throw BackupError.cannotReadPackage(error.localizedDescription)
        }
    }

    deinit { try? handle.close() }

    /// Total bytes the entries expand to.
    var uncompressedTotal: UInt64 { entries.reduce(0) { $0 &+ $1.uncompressedSize } }

    // MARK: - Lookup

    /// `name` at the archive root, or else inside a single wrapper directory
    /// (`senkobak-<id>/name`, `minisbak-<id>/name`, or any one-level folder).
    func entry(named name: String) -> Entry? {
        let normalized = entries.map { ($0, BackupPaths.components(of: $0.name) ?? []) }
        if let bare = normalized.first(where: { $0.1 == [name] && !$0.0.isDirectory }) { return bare.0 }
        return normalized.first(where: { $0.1.count == 2 && $0.1[1] == name && !$0.0.isDirectory })?.0
    }

    /// The entry's content, capped at `limit` bytes of output.
    func data(of entry: Entry, limit: UInt64 = 64 * 1024 * 1024) throws -> Data {
        guard entry.uncompressedSize <= limit else {
            throw BackupError.cannotReadPackage("\(entry.name) is too large to read in memory")
        }
        var out = Data()
        try stream(entry) { out.append($0) }
        return out
    }

    // MARK: - Extraction

    /// Unpacks every entry beneath `root`. Directory entries create folders;
    /// symlinks are never created; a name that is absolute, has a `..`
    /// component, or resolves outside `root` through an existing symlink
    /// stops the extraction before anything of it is written.
    func extractAll(to root: URL, progress: ((String) -> Void)? = nil) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var written = Set<String>()
        for entry in entries {
            try Task.checkCancellation()
            guard let parts = BackupPaths.components(of: entry.name) else {
                throw BackupError.cannotReadPackage(Problem.unsafePath(entry.name).message)
            }
            if parts.isEmpty {
                if entry.isDirectory { continue }
                throw BackupError.cannotReadPackage(Problem.unsafePath(entry.name).message)
            }
            guard let destination = BackupPaths.safeDestination(for: entry.name, in: root) else {
                throw BackupError.cannotReadPackage(Problem.unsafePath(entry.name).message)
            }
            if entry.isDirectory {
                try fm.createDirectory(at: destination, withIntermediateDirectories: true)
                continue
            }
            let key = parts.joined(separator: "/")
            guard written.insert(key).inserted else { continue }
            progress?(entry.name)
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Re-check after creating parents: a parent might be a symlink placed earlier.
            guard BackupPaths.isContained(destination, in: root), !BackupPaths.isSymlink(destination) else {
                throw BackupError.cannotReadPackage(Problem.unsafePath(entry.name).message)
            }
            guard fm.createFile(atPath: destination.path, contents: nil) else {
                throw BackupError.cannotReadPackage("cannot create \(key)")
            }
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            try autoreleasepool {
                try stream(entry) { try output.write(contentsOf: $0) }
            }
        }
    }

    /// Feeds the entry's uncompressed bytes to `sink` in bounded chunks and
    /// checks the CRC-32 at the end.
    func stream(_ entry: Entry, sink: (Data) throws -> Void) throws {
        if entry.uncompressedSize == 0 {
            guard entry.method == 0 || entry.method == 8 else {
                throw BackupError.cannotReadPackage(Problem.unsupportedMethod(entry.method).message)
            }
            return
        }
        let start = try dataOffset(of: entry)
        guard start <= fileSize, entry.compressedSize <= fileSize - start else {
            throw BackupError.cannotReadPackage(Problem.truncated.message)
        }
        try handle.seek(toOffset: start)
        switch entry.method {
        case 0:
            guard entry.compressedSize == entry.uncompressedSize else {
                throw BackupError.cannotReadPackage(Problem.malformed("stored size mismatch").message)
            }
            var remaining = entry.compressedSize
            var crc: UInt32 = 0
            while remaining > 0 {
                let count = Int(min(remaining, UInt64(Self.chunk)))
                let piece = try handle.read(upToCount: count) ?? Data()
                guard piece.count == count else { throw BackupError.cannotReadPackage(Problem.truncated.message) }
                crc = BackupDeflate.crc32(piece, previous: crc)
                try sink(piece)
                remaining -= UInt64(count)
            }
            guard crc == entry.crc32 else { throw BackupError.cannotReadPackage(Problem.damaged(entry.name).message) }
        case 8:
            let result: (crc: UInt32, length: UInt64)
            do {
                result = try BackupDeflate.inflate(from: handle, compressedSize: entry.compressedSize,
                                                   maxOutput: entry.uncompressedSize, sink: sink)
            } catch is BackupDeflate.Failure {
                throw BackupError.cannotReadPackage(Problem.damaged(entry.name).message)
            }
            guard result.length == entry.uncompressedSize, result.crc == entry.crc32 else {
                throw BackupError.cannotReadPackage(Problem.damaged(entry.name).message)
            }
        default:
            throw BackupError.cannotReadPackage(Problem.unsupportedMethod(entry.method).message)
        }
    }

    /// Where the payload starts, from the LOCAL header (its name and extra
    /// lengths may differ from the central directory's).
    private func dataOffset(of entry: Entry) throws -> UInt64 {
        guard entry.localHeaderOffset <= fileSize, fileSize - entry.localHeaderOffset >= 30 else {
            throw BackupError.cannotReadPackage(Problem.truncated.message)
        }
        try handle.seek(toOffset: entry.localHeaderOffset)
        let header = try handle.read(upToCount: 30) ?? Data()
        guard header.count == 30 else { throw BackupError.cannotReadPackage(Problem.truncated.message) }
        var r = ByteReader(header)
        guard r.u32() == 0x0403_4B50 else { throw BackupError.cannotReadPackage(Problem.malformed("local header").message) }
        r.skip(22)
        let nameLength = UInt64(r.u16())
        let extraLength = UInt64(r.u16())
        return entry.localHeaderOffset + 30 + nameLength + extraLength
    }

    // MARK: - Central directory

    private static func readDirectory(_ handle: FileHandle, fileSize: UInt64) throws -> [Entry] {
        guard fileSize >= 22 else {
            guard fileSize >= 4 else { throw Problem.notZip }
            try handle.seek(toOffset: 0)
            let head = try handle.read(upToCount: 4) ?? Data()
            throw head.elementsEqual([0x50, 0x4B, 0x03, 0x04]) ? Problem.truncated : Problem.notZip
        }
        let tailLength = min(fileSize, 65_557)
        try handle.seek(toOffset: fileSize - tailLength)
        let tail = try handle.read(upToCount: Int(tailLength)) ?? Data()
        guard UInt64(tail.count) == tailLength else { throw Problem.truncated }
        let bytes = [UInt8](tail)

        // Scan back for an EOCD whose comment length matches what follows it.
        var eocdIndex: Int?
        var index = bytes.count - 22
        while index >= 0 {
            if bytes[index] == 0x50, bytes[index + 1] == 0x4B, bytes[index + 2] == 0x05, bytes[index + 3] == 0x06 {
                let commentLength = Int(bytes[index + 20]) | Int(bytes[index + 21]) << 8
                if index + 22 + commentLength == bytes.count { eocdIndex = index; break }
            }
            index -= 1
        }
        guard let eocdIndex else {
            // A local header at the start means a ZIP whose end was cut off.
            try handle.seek(toOffset: 0)
            let head = try handle.read(upToCount: 4) ?? Data()
            throw head.elementsEqual([0x50, 0x4B, 0x03, 0x04]) ? Problem.truncated : Problem.notZip
        }
        let eocdOffset = fileSize - tailLength + UInt64(eocdIndex)
        var r = ByteReader(Data(bytes[eocdIndex..<(eocdIndex + 22)]))
        r.skip(4)
        let disk = r.u16(), directoryDisk = r.u16()
        var onDisk = UInt64(r.u16()), total = UInt64(r.u16())
        var directorySize = UInt64(r.u32()), directoryOffset = UInt64(r.u32())
        var directoryLimit = eocdOffset

        // ZIP64: the locator sits immediately before the classic EOCD.
        if eocdOffset >= 20 {
            try handle.seek(toOffset: eocdOffset - 20)
            let locator = try handle.read(upToCount: 20) ?? Data()
            var l = ByteReader(locator)
            if locator.count == 20, l.u32() == 0x0706_4B50 {
                let locatorDisk = l.u32()
                let recordOffset = l.u64()
                let disks = l.u32()
                guard locatorDisk == 0, disks <= 1 else { throw Problem.malformed("multi-disk archive") }
                guard recordOffset <= eocdOffset - 20, eocdOffset - 20 - recordOffset >= 56 else {
                    throw Problem.malformed("zip64 record offset")
                }
                try handle.seek(toOffset: recordOffset)
                let record = try handle.read(upToCount: 56) ?? Data()
                guard record.count == 56 else { throw Problem.truncated }
                var z = ByteReader(record)
                guard z.u32() == 0x0606_4B50 else { throw Problem.malformed("zip64 end record") }
                z.skip(12)
                let disk64 = z.u32(), directoryDisk64 = z.u32()
                guard disk64 == 0, directoryDisk64 == 0 else { throw Problem.malformed("multi-disk archive") }
                onDisk = z.u64(); total = z.u64()
                directorySize = z.u64(); directoryOffset = z.u64()
                directoryLimit = recordOffset
            } else if onDisk == 0xFFFF || total == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
                throw Problem.malformed("zip64 values without a zip64 locator")
            }
        }
        guard disk == 0, directoryDisk == 0 else { throw Problem.malformed("multi-disk archive") }
        guard onDisk == total else { throw Problem.malformed("entry counts disagree") }
        guard directoryOffset <= directoryLimit, directorySize <= directoryLimit - directoryOffset else {
            throw Problem.truncated
        }
        guard total <= directorySize / 46 + 1, directorySize <= 512 * 1024 * 1024 else {
            throw Problem.malformed("entry count")
        }
        if total == 0 { return [] }

        try handle.seek(toOffset: directoryOffset)
        let directory = try handle.read(upToCount: Int(directorySize)) ?? Data()
        guard UInt64(directory.count) == directorySize else { throw Problem.truncated }
        var d = ByteReader(directory)
        var entries: [Entry] = []
        entries.reserveCapacity(Int(total))
        for _ in 0..<total {
            guard d.remaining >= 46 else { throw Problem.malformed("central directory") }
            guard d.u32() == 0x0201_4B50 else { throw Problem.malformed("central header") }
            d.skip(4)
            let flags = d.u16()
            let method = d.u16()
            d.skip(4)
            let crc = d.u32()
            var compressed = UInt64(d.u32())
            var uncompressed = UInt64(d.u32())
            let nameLength = Int(d.u16()), extraLength = Int(d.u16()), commentLength = Int(d.u16())
            let entryDisk = d.u16()
            d.skip(6)
            var localOffset = UInt64(d.u32())
            guard d.remaining >= nameLength + extraLength + commentLength else { throw Problem.malformed("central header") }
            let nameData = d.take(nameLength)
            let extra = d.take(extraLength)
            d.skip(commentLength)
            guard entryDisk == 0 || entryDisk == 0xFFFF else { throw Problem.malformed("multi-disk archive") }

            let needUncompressed = uncompressed == 0xFFFF_FFFF
            let needCompressed = compressed == 0xFFFF_FFFF
            let needOffset = localOffset == 0xFFFF_FFFF
            if needUncompressed || needCompressed || needOffset {
                guard let values = zip64Values(extra) else { throw Problem.malformed("missing zip64 field") }
                var v = ByteReader(values)
                if needUncompressed { guard v.remaining >= 8 else { throw Problem.malformed("missing zip64 field") }; uncompressed = v.u64() }
                if needCompressed { guard v.remaining >= 8 else { throw Problem.malformed("missing zip64 field") }; compressed = v.u64() }
                if needOffset { guard v.remaining >= 8 else { throw Problem.malformed("missing zip64 field") }; localOffset = v.u64() }
            }
            guard localOffset < directoryOffset else {
                throw Problem.malformed("entry offset")
            }
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            entries.append(Entry(name: name, method: method, flags: flags, crc32: crc, compressedSize: compressed,
                                 uncompressedSize: uncompressed, localHeaderOffset: localOffset))
        }
        return entries
    }

    private static func zip64Values(_ extra: Data) -> Data? {
        var r = ByteReader(extra)
        while r.remaining >= 4 {
            let tag = r.u16()
            let length = Int(r.u16())
            guard r.remaining >= length else { return nil }
            let body = r.take(length)
            if tag == 0x0001 { return body }
        }
        return nil
    }
}

/// Little-endian cursor over bytes that were already bounds-checked by length.
struct ByteReader {
    private let bytes: [UInt8]
    private var cursor = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    var remaining: Int { bytes.count - cursor }

    mutating func skip(_ count: Int) { cursor = min(bytes.count, cursor + count) }

    mutating func take(_ count: Int) -> Data {
        let end = min(bytes.count, cursor + count)
        defer { cursor = end }
        return Data(bytes[cursor..<end])
    }

    mutating func u16() -> UInt16 { UInt16(truncatingIfNeeded: read(2)) }
    mutating func u32() -> UInt32 { UInt32(truncatingIfNeeded: read(4)) }
    mutating func u64() -> UInt64 { read(8) }

    private mutating func read(_ count: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<count where cursor + i < bytes.count {
            value |= UInt64(bytes[cursor + i]) << (8 * UInt64(i))
        }
        cursor = min(bytes.count, cursor + count)
        return value
    }
}
