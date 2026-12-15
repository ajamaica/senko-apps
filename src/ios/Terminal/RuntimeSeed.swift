import Foundation
import zlib

/// Extract the bundled, regular-file seed into a new directory. Guest symlinks
/// are metadata plus payload bytes; ZIP entries never become host symlinks.
enum RuntimeSeed {
    private struct Invalid: LocalizedError {
        let message: String
        var errorDescription: String? { "Invalid Linux seed: " + message }
    }
    private struct Entry {
        let path: String
        let directory: Bool
        let method: UInt16
        let crc: UInt32
        let compressed: Int
        let size: Int
        let offset: Int
        let name: Data
    }
    static func extract(_ archive: URL, to destination: URL) throws {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: destination.path) else { throw Invalid(message: "destination already exists") }
        let attributes = try fm.attributesOfItem(atPath: archive.path)
        guard let size = attributes[.size] as? NSNumber, (22...64 * 1024 * 1024).contains(size.intValue) else {
            throw Invalid(message: "archive size")
        }
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        func u16(_ offset: Int) throws -> UInt16 {
            guard offset >= 0, offset <= data.count - 2 else { throw Invalid(message: "truncated header") }
            return UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
        }
        func u32(_ offset: Int) throws -> UInt32 {
            UInt32(try u16(offset)) | UInt32(try u16(offset + 2)) << 16
        }
        let end = try stride(from: data.count - 22, through: max(0, data.count - 65557), by: -1).first {
            try u32($0) == 0x06054b50 && $0 + 22 + Int(u16($0 + 20)) == data.count
        }
        guard let end, try u16(end + 4) == 0, try u16(end + 6) == 0,
              try u16(end + 8) == u16(end + 10) else { throw Invalid(message: "central directory") }
        let count = Int(try u16(end + 10))
        let central = Int(try u32(end + 16))
        guard count > 0, count <= 16384, central + Int(try u32(end + 12)) == end else {
            throw Invalid(message: "entry count or central directory size")
        }
        var cursor = central
        var entries: [Entry] = []
        var paths = Set<String>()
        var expanded = 0
        for _ in 0..<count {
            guard try u32(cursor) == 0x02014b50, try u16(cursor + 8) & 1 == 0,
                  try u16(cursor + 34) == 0 else { throw Invalid(message: "entry header") }
            let nameLength = Int(try u16(cursor + 28))
            let next = cursor + 46 + nameLength + Int(try u16(cursor + 30)) + Int(try u16(cursor + 32))
            guard next <= end else { throw Invalid(message: "truncated entry") }
            let name = data.subdata(in: cursor + 46..<cursor + 46 + nameLength)
            guard let raw = String(data: name, encoding: .utf8), raw.hasPrefix("alpine-rootfs/"), !raw.contains("\0") else {
                throw Invalid(message: "entry name")
            }
            let directory = raw.hasSuffix("/")
            let path = String(raw.dropFirst("alpine-rootfs/".count).dropLast(directory ? 1 : 0))
            let kind = (try u32(cursor + 38) >> 16) & 0o170000
            guard kind == 0 || kind == (directory ? 0o040000 : 0o100000) else { throw Invalid(message: "host link or special file") }
            if !path.isEmpty {
                let parts = path.split(separator: "/", omittingEmptySubsequences: false)
                guard !path.hasPrefix("/"), path.utf8.count <= 4096,
                      parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }), paths.insert(path).inserted else {
                    throw Invalid(message: "unsafe or duplicate path")
                }
            } else if !directory { throw Invalid(message: "empty file path") }
            let size = Int(try u32(cursor + 24))
            expanded += size
            guard expanded <= 64 * 1024 * 1024 else { throw Invalid(message: "expanded size") }
            entries.append(Entry(path: path, directory: directory, method: try u16(cursor + 10), crc: try u32(cursor + 16),
                compressed: Int(try u32(cursor + 20)), size: size, offset: Int(try u32(cursor + 42)), name: name))
            cursor = next
        }
        guard cursor == end else { throw Invalid(message: "central directory length") }
        let parent = destination.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appendingPathComponent(".senko-seed-" + UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }
        for entry in entries {
            guard try u32(entry.offset) == 0x04034b50, try u16(entry.offset + 6) & 1 == 0,
                  try u16(entry.offset + 8) == entry.method else { throw Invalid(message: "local header") }
            let nameLength = Int(try u16(entry.offset + 26))
            let start = entry.offset + 30 + nameLength + Int(try u16(entry.offset + 28))
            guard start <= central, entry.compressed <= central - start,
                  nameLength == entry.name.count,
                  data.subdata(in: entry.offset + 30..<entry.offset + 30 + nameLength) == entry.name else {
                throw Invalid(message: "local entry bounds or name")
            }
            let packed = data.subdata(in: start..<start + entry.compressed)
            let bytes: Data
            switch entry.method {
            case 0:
                guard packed.count == entry.size else { throw Invalid(message: "stored size") }
                bytes = packed
            case 8: bytes = try inflate(packed, size: entry.size)
            default: throw Invalid(message: "unsupported compression")
            }
            let checksum = bytes.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt($0.count)) }
            guard UInt32(checksum) == entry.crc else { throw Invalid(message: "checksum mismatch") }
            if entry.path.isEmpty { continue }
            let target = staging.appendingPathComponent(entry.path)
            if entry.directory {
                guard bytes.isEmpty else { throw Invalid(message: "nonempty directory") }
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
            } else {
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: target, options: .withoutOverwriting)
            }
        }
        let busybox = try FileHandle(forReadingFrom: staging.appendingPathComponent("data/bin/busybox"))
        defer { try? busybox.close() }
        let elf = try busybox.read(upToCount: 64) ?? Data()
        guard elf.count == 64, elf.prefix(4) == Data([0x7f, 0x45, 0x4c, 0x46]), elf[4] == 2,
              elf[5] == 1, elf[18] == 183, elf[19] == 0,
              fm.fileExists(atPath: staging.appendingPathComponent("metadata.json").path)
                || fm.fileExists(atPath: staging.appendingPathComponent("meta.db").path) else {
            throw Invalid(message: "AArch64 runtime or metadata is missing")
        }
        try "aarch64".write(to: staging.appendingPathComponent(".arch"), atomically: true, encoding: .utf8)
        try fm.moveItem(at: staging, to: destination)
    }
    private static func inflate(_ packed: Data, size: Int) throws -> Data {
        var output = Data(count: max(1, size))
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Invalid(message: "decompressor setup")
        }
        defer { inflateEnd(&stream) }
        let status = packed.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { result in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = result.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(result.count)
                return zlib.inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_in == packed.count, stream.total_out == size else {
            throw Invalid(message: "truncated compressed entry")
        }
        return output.prefix(size)
    }
}
