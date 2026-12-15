import Foundation
import SenkoDecks

/// Worker-owned handle. All calls, including destruction, stay on the owning queue.
final class DeckSession {
    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }
    private var handle: UInt64 = 0
    private(set) var revision: UInt64 = 0
    init(create: Data) throws { try open(action: UInt32(SD_CREATE), bytes: create) }
    init(file: Data, name: String) throws {
        let nameBytes = Data(name.utf8)
        guard !nameBytes.isEmpty, nameBytes.count <= 240 else { throw Failure(message: "Choose a shorter file name.") }
        var packet = Data([UInt8(nameBytes.count & 255), UInt8(nameBytes.count >> 8)])
        packet.append(nameBytes); packet.append(file)
        try open(action: UInt32(SD_OPEN), bytes: packet)
    }
    deinit { if handle != 0 { _ = sd_call(UInt32(SD_CLOSE), handle, 0, nil, 0) } }
    private func open(action: UInt32, bytes: Data) throws {
        let result = bytes.withUnsafeBytes { sd_call(action, 0, 0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        do { _ = try consume(result); handle = result.session }
        catch { if result.session != 0 { _ = sd_call(UInt32(SD_CLOSE), result.session, 0, nil, 0) }; throw error }
    }
    func call(_ action: UInt32, _ input: Data = Data()) throws -> Data {
        try call(action, revision: revision, input)
    }
    /// `action` at an explicit revision instead of the session's own: SD_HISTORY_SQUASH checks the revision after Ask
    /// Senko's last change, which another writer may have moved past.
    func call(_ action: UInt32, revision expected: UInt64, _ input: Data = Data()) throws -> Data {
        try input.withUnsafeBytes { try consume(sd_call(action, handle, expected, input.isEmpty ? nil : $0.bindMemory(to: UInt8.self).baseAddress, $0.count)) }
    }
    private func consume(_ result: SdResult) throws -> Data {
        defer { if result.buffer != 0 { _ = sd_call(UInt32(SD_RELEASE), result.buffer, 0, nil, 0) } }
        let bytes = result.data.map { Data(bytes: $0, count: result.len) } ?? Data()
        guard result.status == 0 else { throw Failure(message: String(data: bytes, encoding: .utf8) ?? "Could not complete this presentation edit.") }
        if result.revision > 0 { revision = result.revision }
        return bytes
    }
}
