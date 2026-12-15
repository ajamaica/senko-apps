import Foundation
import SenkoSkillArchive

/// Native byte transport for the shared Rust skill archive codec.
enum SkillArchive {
    struct Entry {
        let name: String
        let data: Data
        var isDirectory: Bool { name.hasSuffix("/") }
    }
    enum Failure: Error { case invalidArchive }
    static let archiveLimit = 20 * 1024 * 1024
    private static let packetLimit = 64 * 1024 * 1024

    static func decode(_ archive: Data) throws -> [Entry] {
        guard archive.count <= archiveLimit else { throw Failure.invalidArchive }
        let packet = try call(1, archive)
        var cursor = 0
        func take(_ count: Int) throws -> Data {
            guard count <= packet.count - cursor else { throw Failure.invalidArchive }
            defer { cursor += count }
            return packet.subdata(in: cursor..<cursor + count)
        }
        func integer() throws -> Int {
            try take(4).enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
        }
        guard try take(4) == Data("SKA1".utf8) else { throw Failure.invalidArchive }
        let count = try integer()
        guard count <= 2048 else { throw Failure.invalidArchive }
        var entries: [Entry] = []
        for _ in 0..<count {
            let nameCount = try integer(), dataCount = try integer()
            guard let name = String(data: try take(nameCount), encoding: .utf8) else { throw Failure.invalidArchive }
            entries.append(Entry(name: name, data: try take(dataCount)))
        }
        guard cursor == packet.count else { throw Failure.invalidArchive }
        return entries
    }

    static func encode(files: [(relativePath: String, data: Data)]) throws -> Data {
        guard files.count <= 2048 else { throw Failure.invalidArchive }
        var packet = Data("SKA1".utf8)
        func integer(_ value: Int) {
            var little = UInt32(value).littleEndian
            withUnsafeBytes(of: &little) { packet.append(contentsOf: $0) }
        }
        integer(files.count)
        var expanded = 0
        for file in files {
            let name = Data(file.relativePath.utf8)
            guard name.count <= Int(UInt16.max), file.data.count <= 40 * 1024 * 1024 - expanded,
                  name.count + file.data.count + 8 <= packetLimit - packet.count else { throw Failure.invalidArchive }
            expanded += file.data.count
            integer(name.count); integer(file.data.count)
            packet.append(name); packet.append(file.data)
        }
        return try call(2, packet)
    }

    private static func call(_ action: UInt32, _ input: Data) throws -> Data {
        let reply = input.withUnsafeBytes { sa_call(action, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        defer { sa_release(reply.data, reply.len) }
        guard reply.status == 0, reply.len <= packetLimit, let bytes = reply.data else { throw Failure.invalidArchive }
        return Data(bytes: bytes, count: reply.len)
    }
}
