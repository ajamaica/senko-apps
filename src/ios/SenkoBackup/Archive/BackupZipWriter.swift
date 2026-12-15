import CryptoKit
import Foundation

/// Writes a PKZIP archive front to back, one entry at a time.
///
/// Each local header carries the real CRC-32 and both sizes (the data-descriptor
/// flag is never set), so any reader, streaming or not, can walk the archive.
/// ZIP64 fields appear only for values that need them. After any failed
/// operation the writer is poisoned and refuses further work.
final class BackupZipWriter {
    struct Written {
        let name: String
        let storedBytes: UInt64
        /// SHA-256 of the bytes as stored in the package (pre-compression).
        let sha256: String
        let deflated: Bool
    }

    private struct CentralRecord {
        let name: Data
        let flags: UInt16
        let method: UInt16
        let crc: UInt32
        let compressed: UInt64
        let uncompressed: UInt64
        let offset: UInt64
    }

    static let maxDeflateSize = 32 * 1024 * 1024
    static let probeSize = 64 * 1024
    private static let copyChunk = 4 * 1024 * 1024
    private static let sentinel32: UInt64 = 0xFFFF_FFFF

    private let handle: FileHandle
    private var offset: UInt64 = 0
    private var records: [CentralRecord] = []
    private var names = Set<String>()
    private var poisoned = false
    private var finished = false

    /// Creates (or replaces) the archive at `url`.
    init(url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        guard fm.createFile(atPath: url.path, contents: nil) else {
            throw BackupError.writeFailed(url.lastPathComponent)
        }
        handle = try FileHandle(forWritingTo: url)
    }

    deinit { try? handle.close() }

    var entryCount: Int { records.count }

    // MARK: - Adding entries

    @discardableResult
    func addDirectory(name: String) throws -> Written? {
        let dirName = name.hasSuffix("/") ? name : name + "/"
        return try guarded {
            guard try reserve(dirName) else { return nil }
            try writeEntry(name: dirName, method: 0, crc: 0, payloadSize: 0, uncompressed: 0) {}
            return Written(name: dirName, storedBytes: 0, sha256: Self.emptySHA, deflated: false)
        }
    }

    @discardableResult
    func addData(_ data: Data, name: String) throws -> Written? {
        try guarded {
            guard try reserve(name) else { return nil }
            let crc = BackupDeflate.crc32(data)
            let sha = Self.hex(SHA256.hash(data: data))
            if Self.shouldDeflate(prefix: data.prefix(Self.probeSize), totalSize: data.count),
               let packed = try? BackupDeflate.compress(data), packed.count < data.count {
                try writeEntry(name: name, method: 8, crc: crc, payloadSize: UInt64(packed.count),
                               uncompressed: UInt64(data.count)) { try self.write(packed) }
                return Written(name: name, storedBytes: UInt64(data.count), sha256: sha, deflated: true)
            }
            try writeEntry(name: name, method: 0, crc: crc, payloadSize: UInt64(data.count),
                           uncompressed: UInt64(data.count)) { try self.write(data) }
            return Written(name: name, storedBytes: UInt64(data.count), sha256: sha, deflated: false)
        }
    }

    /// Adds a file from disk. The content is read twice (sizing pass, then copy);
    /// a file that changes between the passes fails the write.
    @discardableResult
    func addFile(at source: URL, name: String) throws -> Written? {
        try guarded {
            guard try reserve(name) else { return nil }
            let size = try Self.fileSize(source)
            if size > 0, size <= UInt64(Self.maxDeflateSize) {
                let data = try Data(contentsOf: source)
                guard UInt64(data.count) == size else { throw BackupError.writeFailed("\(name) changed while packaging") }
                let crc = BackupDeflate.crc32(data)
                let sha = Self.hex(SHA256.hash(data: data))
                if Self.shouldDeflate(prefix: data.prefix(Self.probeSize), totalSize: data.count),
                   let packed = try? BackupDeflate.compress(data), packed.count < data.count {
                    try writeEntry(name: name, method: 8, crc: crc, payloadSize: UInt64(packed.count),
                                   uncompressed: size) { try self.write(packed) }
                    return Written(name: name, storedBytes: size, sha256: sha, deflated: true)
                }
                // Already in memory: store this snapshot as read.
                try writeEntry(name: name, method: 0, crc: crc, payloadSize: size, uncompressed: size) {
                    try self.write(data)
                }
                return Written(name: name, storedBytes: size, sha256: sha, deflated: false)
            }
            // Stored: a sizing pass for CRC and hash, then the copy, re-checked.
            let first = try Self.scan(source)
            guard first.length == size else { throw BackupError.writeFailed("\(name) changed while packaging") }
            try writeEntry(name: name, method: 0, crc: first.crc, payloadSize: size, uncompressed: size) {
                let input = try FileHandle(forReadingFrom: source)
                defer { try? input.close() }
                var crc: UInt32 = 0
                var copied: UInt64 = 0
                while true {
                    let chunk = try autoreleasepool { try input.read(upToCount: Self.copyChunk) ?? Data() }
                    if chunk.isEmpty { break }
                    copied += UInt64(chunk.count)
                    guard copied <= size else { throw BackupError.writeFailed("\(name) grew while packaging") }
                    crc = BackupDeflate.crc32(chunk, previous: crc)
                    try self.write(chunk)
                }
                guard copied == size, crc == first.crc else {
                    throw BackupError.writeFailed("\(name) changed while packaging")
                }
            }
            return Written(name: name, storedBytes: size, sha256: first.sha256, deflated: false)
        }
    }

    /// Writes the central directory and end records and closes the file.
    func finish() throws {
        try guarded {
            guard !finished else { return }
            let directoryStart = offset
            for record in records { try writeCentral(record) }
            let directorySize = offset - directoryStart
            let count = UInt64(records.count)
            let needs64 = count >= 0xFFFF || directorySize >= Self.sentinel32 || directoryStart >= Self.sentinel32
            if needs64 {
                let recordOffset = offset
                var z = ByteWriter()
                z.u32(0x0606_4B50)
                z.u64(44)
                z.u16(45); z.u16(45)
                z.u32(0); z.u32(0)
                z.u64(count); z.u64(count)
                z.u64(directorySize); z.u64(directoryStart)
                z.u32(0x0706_4B50)
                z.u32(0); z.u64(recordOffset); z.u32(1)
                try write(z.data)
            }
            var end = ByteWriter()
            end.u32(0x0605_4B50)
            end.u16(0); end.u16(0)
            end.u16(UInt16(min(count, 0xFFFF))); end.u16(UInt16(min(count, 0xFFFF)))
            end.u32(UInt32(min(directorySize, Self.sentinel32)))
            end.u32(UInt32(min(directoryStart, Self.sentinel32)))
            end.u16(0)
            try write(end.data)
            try handle.synchronize()
            try handle.close()
            finished = true
        }
    }

    // MARK: - Compression choice

    /// Deflate only small, non-empty content that doesn't look already compressed
    /// and whose first 64 KiB shrink to at most 95% in a trial run.
    static func shouldDeflate(prefix: Data, totalSize: Int) -> Bool {
        guard totalSize > 0, totalSize <= maxDeflateSize, !prefix.isEmpty else { return false }
        if hasCompressedSignature(prefix) { return false }
        guard let trial = try? BackupDeflate.compress(prefix, level: 1) else { return false }
        return Double(trial.count) <= Double(prefix.count) * 0.95
    }

    static func hasCompressedSignature(_ data: Data) -> Bool {
        let bytes = [UInt8](data.prefix(12))
        func starts(_ signature: [UInt8]) -> Bool { bytes.count >= signature.count && Array(bytes.prefix(signature.count)) == signature }
        let signatures: [[UInt8]] = [
            [0xFF, 0xD8, 0xFF],                   // JPEG
            [0x89, 0x50, 0x4E, 0x47],             // PNG
            [0x47, 0x49, 0x46, 0x38],             // GIF
            [0x52, 0x49, 0x46, 0x46],             // RIFF (WebP, WAV, AVI)
            [0x50, 0x4B, 0x03, 0x04],             // ZIP
            [0x25, 0x50, 0x44, 0x46],             // PDF
            [0x49, 0x44, 0x33],                   // ID3 (MP3)
            [0x4F, 0x67, 0x67, 0x53],             // OGG
            [0x66, 0x4C, 0x61, 0x43],             // FLAC
            [0x1A, 0x45, 0xDF, 0xA3],             // Matroska / WebM
            [0x42, 0x5A, 0x68],                   // bzip2
            [0x1F, 0x8B],                         // gzip
            [0xFD, 0x37, 0x7A, 0x58, 0x5A],       // xz
            [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C], // 7z
            [0x52, 0x61, 0x72, 0x21],             // RAR
        ]
        if signatures.contains(where: starts) { return true }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] & 0xE0 == 0xE0 { return true } // MP3 frame sync
        if bytes.count >= 8, Array(bytes[4..<8]) == [0x66, 0x74, 0x79, 0x70] { return true } // ISO-BMFF ftyp
        return false
    }

    // MARK: - Internals

    private func guarded<T>(_ body: () throws -> T) throws -> T {
        guard !poisoned else { throw BackupError.writeFailed("archive writer is in a failed state") }
        guard !finished else { throw BackupError.writeFailed("archive already finished") }
        do {
            return try body()
        } catch {
            poisoned = true
            throw error
        }
    }

    /// False when an entry with this name already exists (first one wins).
    private func reserve(_ name: String) throws -> Bool {
        guard name.utf8.count <= 0xFFFF else { throw BackupError.writeFailed("entry name too long") }
        guard !name.isEmpty else { throw BackupError.writeFailed("empty entry name") }
        return names.insert(name).inserted
    }

    private func writeEntry(name: String, method: UInt16, crc: UInt32, payloadSize: UInt64, uncompressed: UInt64,
                            payload: () throws -> Void) throws {
        let nameBytes = Data(name.utf8)
        let flags: UInt16 = nameBytes.allSatisfy { $0 < 0x80 } ? 0 : 0x0800
        let headerOffset = offset
        let zip64 = uncompressed >= Self.sentinel32 || payloadSize >= Self.sentinel32 || headerOffset >= Self.sentinel32
        var header = ByteWriter()
        header.u32(0x0403_4B50)
        header.u16(zip64 ? 45 : 20)
        header.u16(flags)
        header.u16(method)
        header.u16(0); header.u16(0)
        header.u32(crc)
        header.u32(zip64 ? UInt32(Self.sentinel32) : UInt32(payloadSize))
        header.u32(zip64 ? UInt32(Self.sentinel32) : UInt32(uncompressed))
        header.u16(UInt16(nameBytes.count))
        header.u16(zip64 ? 20 : 0)
        header.bytes(nameBytes)
        if zip64 {
            header.u16(0x0001); header.u16(16)
            header.u64(uncompressed); header.u64(payloadSize)
        }
        try write(header.data)
        let before = offset
        try payload()
        guard offset - before == payloadSize else { throw BackupError.writeFailed("\(name) size mismatch") }
        records.append(CentralRecord(name: nameBytes, flags: flags, method: method, crc: crc,
                                     compressed: payloadSize, uncompressed: uncompressed, offset: headerOffset))
    }

    private func writeCentral(_ r: CentralRecord) throws {
        var extra = ByteWriter()
        let bigUncompressed = r.uncompressed >= Self.sentinel32
        let bigCompressed = r.compressed >= Self.sentinel32
        let bigOffset = r.offset >= Self.sentinel32
        if bigUncompressed { extra.u64(r.uncompressed) }
        if bigCompressed { extra.u64(r.compressed) }
        if bigOffset { extra.u64(r.offset) }
        let zip64 = bigUncompressed || bigCompressed || bigOffset
        var c = ByteWriter()
        c.u32(0x0201_4B50)
        c.u16(zip64 ? 45 : 20)
        c.u16(zip64 ? 45 : 20)
        c.u16(r.flags)
        c.u16(r.method)
        c.u16(0); c.u16(0)
        c.u32(r.crc)
        c.u32(bigCompressed ? UInt32(Self.sentinel32) : UInt32(r.compressed))
        c.u32(bigUncompressed ? UInt32(Self.sentinel32) : UInt32(r.uncompressed))
        c.u16(UInt16(r.name.count))
        c.u16(zip64 ? UInt16(4 + extra.data.count) : 0)
        c.u16(0); c.u16(0); c.u16(0)
        c.u32(0)
        c.u32(bigOffset ? UInt32(Self.sentinel32) : UInt32(r.offset))
        c.bytes(r.name)
        if zip64 {
            c.u16(0x0001); c.u16(UInt16(extra.data.count))
            c.bytes(extra.data)
        }
        try write(c.data)
    }

    private func write(_ data: Data) throws {
        try handle.write(contentsOf: data)
        offset += UInt64(data.count)
    }

    private static func scan(_ url: URL) throws -> (crc: UInt32, length: UInt64, sha256: String) {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var hasher = SHA256()
        var crc: UInt32 = 0
        var length: UInt64 = 0
        while true {
            let chunk = try autoreleasepool { try input.read(upToCount: copyChunk) ?? Data() }
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
            crc = BackupDeflate.crc32(chunk, previous: crc)
            length += UInt64(chunk.count)
        }
        return (crc, length, hex(hasher.finalize()))
    }

    static func fileSize(_ url: URL) throws -> UInt64 {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes[.size] as? NSNumber)?.uint64Value ?? 0
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static let emptySHA = hex(SHA256.hash(data: Data()))
}

/// Little-endian byte assembly for ZIP records.
struct ByteWriter {
    private(set) var data = Data()
    mutating func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func u64(_ v: UInt64) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
    mutating func bytes(_ d: Data) { data.append(d) }
}
