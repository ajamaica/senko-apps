import Foundation
import SenkoVideos

/// Worker-owned FilmCraft handle. Copy every result before releasing Rust memory.
final class VideoSession {
    struct Reply: Sendable { let bytes: Data; let revision: UInt64 }
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }
    private var handle: UInt64 = 0
    private(set) var revision: UInt64 = 1
    init(root: URL, create: Data? = nil, bundle: Bool = false, transfer: UInt64 = 0) throws {
        var input: [String: Any] = ["root": root.path]
        input["transfer"] = transfer
        if let create { input["params"] = try JSONSerialization.jsonObject(with: create) }
        let bytes = try JSONSerialization.data(withJSONObject: input)
        let result = bytes.withUnsafeBytes { sv_call(bundle ? 15 : create == nil ? 2 : 1, 0, 0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        do { _ = try Self.consume(result); handle = result.session; revision = result.revision }
        catch { if result.session != 0 { _ = sv_call(10, result.session, 0, nil, 0) }; throw error }
    }
    deinit { if handle != 0 { _ = sv_call(10, handle, 0, nil, 0) } }
    /// `expected`: the revision the call is checked against (Ask Senko's last read); nil: the last one this session saw.
    func call(_ action: UInt32, _ input: Data = Data(), expected: UInt64? = nil) throws -> Reply {
        let result = input.withUnsafeBytes { sv_call(action, handle, expected ?? revision, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        let reply = try Self.consume(result)
        if result.revision != 0 { revision = result.revision }
        return reply
    }
    func close() throws { _ = try call(13); _ = try call(10); handle = 0 }
    static func agent(_ args: [String], library: URL) throws -> Data {
        let input: [String: Any] = ["library": library.path, "newProject": UUID().uuidString, "args": args]
        let bytes = try JSONSerialization.data(withJSONObject: input)
        return try bytes.withUnsafeBytes { try consume(sv_call(16, 0, 0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)).bytes }
    }
    private static func consume(_ result: SvResult) throws -> Reply {
        defer { if result.buffer != 0 { _ = sv_call(11, result.buffer, 0, nil, 0) } }
        let bytes = result.data.map { Data(bytes: $0, count: result.len) } ?? Data()
        guard result.status == 0 else {
            let message = String(data: bytes, encoding: .utf8) ?? ""
            throw Failure(message: message.isEmpty ? AppLocalized("The video engine could not complete this operation.") : message)
        }
        return Reply(bytes: bytes, revision: result.revision)
    }
}
