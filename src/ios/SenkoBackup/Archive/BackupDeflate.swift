import Foundation
import zlib

/// Raw DEFLATE (ZIP method 8) and CRC-32 through the system zlib.
enum BackupDeflate {
    struct Failure: Error {}

    static func crc32(_ data: Data, previous: UInt32 = 0) -> UInt32 {
        var crc = uLong(previous)
        data.withUnsafeBytes { raw in
            guard var pointer = raw.bindMemory(to: Bytef.self).baseAddress else { return }
            var remaining = raw.count
            while remaining > 0 {
                let chunk = min(remaining, Int(Int32.max))
                crc = zlib.crc32(crc, pointer, uInt(chunk))
                pointer += chunk
                remaining -= chunk
            }
        }
        return UInt32(truncatingIfNeeded: crc)
    }

    /// Compresses `data` into a raw DEFLATE stream.
    static func compress(_ data: Data, level: Int32 = 6) throws -> Data {
        var stream = z_stream()
        guard deflateInit2_(&stream, level, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                            ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw Failure() }
        defer { deflateEnd(&stream) }
        var output = Data(count: Int(deflateBound(&stream, uLong(data.count))) + 64)
        let produced: Int = try data.withUnsafeBytes { input in
            try output.withUnsafeMutableBytes { out in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(input.count)
                stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(out.count)
                guard deflate(&stream, Z_FINISH) == Z_STREAM_END else { throw Failure() }
                return Int(stream.total_out)
            }
        }
        output.count = produced
        return output
    }

    /// Streams `compressedSize` bytes of raw DEFLATE from `input` to `sink`,
    /// refusing to produce more than `maxOutput` bytes. Returns the CRC-32 and
    /// length of what was produced.
    static func inflate(from input: FileHandle, compressedSize: UInt64, maxOutput: UInt64,
                        sink: (Data) throws -> Void) throws -> (crc: UInt32, length: UInt64) {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Failure()
        }
        defer { inflateEnd(&stream) }
        var remaining = compressedSize
        var crc: UInt32 = 0
        var produced: UInt64 = 0
        let outCapacity = 1 << 20
        var outBuffer = Data(count: outCapacity)
        var finished = false
        while !finished {
            let readCount = Int(min(remaining, UInt64(1 << 20)))
            let chunk = readCount > 0 ? (try input.read(upToCount: readCount) ?? Data()) : Data()
            guard chunk.count == readCount else { throw Failure() }
            remaining -= UInt64(chunk.count)
            try chunk.withUnsafeBytes { inputBytes in
                stream.next_in = UnsafeMutablePointer(mutating: inputBytes.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(inputBytes.count)
                repeat {
                    let (status, written): (Int32, Int) = outBuffer.withUnsafeMutableBytes { out in
                        stream.next_out = out.bindMemory(to: Bytef.self).baseAddress
                        stream.avail_out = uInt(outCapacity)
                        let status = zlib.inflate(&stream, Z_NO_FLUSH)
                        return (status, outCapacity - Int(stream.avail_out))
                    }
                    guard status == Z_OK || status == Z_STREAM_END || (status == Z_BUF_ERROR && written == 0) else {
                        throw Failure()
                    }
                    if written > 0 {
                        produced += UInt64(written)
                        guard produced <= maxOutput else { throw Failure() }
                        let piece = outBuffer.prefix(written)
                        crc = crc32(piece, previous: crc)
                        try sink(piece)
                    }
                    if status == Z_STREAM_END { finished = true; break }
                    if status == Z_BUF_ERROR { break }
                } while stream.avail_out == 0 || stream.avail_in > 0
            }
            if !finished && remaining == 0 && readCount == 0 { throw Failure() }
        }
        return (crc, produced)
    }
}
