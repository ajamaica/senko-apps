import Foundation
import SenkoCode

/// One `se_call` answer, copied out of the core before its buffer was released.
struct CodeOutput: Sendable {
    let bytes: Data
    let project: UInt64
    let revision: UInt64

    func decode<T: Decodable>(_ type: T.Type) throws -> T {
        do { return try JSONDecoder().decode(type, from: bytes) }
        catch { throw CodeNative.BridgeError(status: CodeNative.Status.panic, message: "unreadable answer") }
    }
}

/// The only caller of `se_call` (src/shared/core/include/senko_code.h). Every returned buffer is released here
/// (`SE_RELEASE`) after its bytes are copied, on every path. A failing status, a panic included, is thrown as
/// `BridgeError`; nothing here traps. Calls on one project are serialized by its `CodeSession`'s lock; clones, which
/// belong to no project, are safe from any thread. Android twin: code/core/CodeNative.java.
final class CodeNative {
    private init() {}

    enum Status {
        static let ok = UInt32(SE_OK)
        static let invalid = UInt32(SE_INVALID)
        static let handle = UInt32(SE_HANDLE)
        static let stale = UInt32(SE_STALE)
        static let limit = UInt32(SE_LIMIT)
        static let io = UInt32(SE_IO)
        static let diskChanged = UInt32(SE_DISK_CHANGED)
        static let panic = UInt32(SE_PANIC)
    }

    /// A refused call. `code` is the engine's stable failure code (`senko_code.h`: "exists", "readOnly", "busy"…), ""
    /// when the answer had none (a status-only result); hosts decide on it, never on `message`. `message` is the
    /// engine's English text (paths in it are project-relative): never shown, never logged.
    struct BridgeError: LocalizedError, Equatable, Sendable {
        let status: UInt32
        let code: String
        let message: String
        let revision: UInt64
        /// The refusal's `detail` (git's paths, kept files), nil when it had none.
        var detail: CodeFailureDetail? = nil

        init(status: UInt32, code: String = "", message: String, revision: UInt64 = 0, detail: CodeFailureDetail? = nil) {
            self.status = status
            self.code = code
            self.message = message
            self.revision = revision
            self.detail = detail
        }

        /// A failure answer's body: `{"code","message","detail"}`, or nothing.
        init(status: UInt32, body: Data, revision: UInt64) {
            struct Body: Decodable { let code: String?; let message: String? }
            // Read apart, so a detail of another shape (an SSH host's) never loses the code.
            struct Detailed: Decodable { let detail: CodeFailureDetail? }
            let parsed = body.isEmpty ? nil : try? JSONDecoder().decode(Body.self, from: body)
            let detail = body.isEmpty ? nil : (try? JSONDecoder().decode(Detailed.self, from: body))?.detail
            self.init(status: status, code: parsed?.code ?? "", message: parsed?.message ?? "", revision: revision,
                      detail: detail)
        }
    }

    /// The core refuses inputs over 64 MiB before doing any work; checked here so nothing larger is handed over.
    static let maxInput = 64 << 20

    static func call(_ action: CodeAction, project: UInt64 = 0, revision: UInt64 = 0, json: Data? = nil) throws -> CodeOutput {
        if let json, json.count > maxInput { throw BridgeError(status: Status.limit, message: "input too large") }
        let result: SeResult
        if let json, !json.isEmpty {
            result = json.withUnsafeBytes { raw in
                se_call(action.rawValue, project, revision, raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
            }
        } else {
            result = se_call(action.rawValue, project, revision, nil, 0)
        }
        defer { if result.buffer != 0 { _ = se_call(CodeAction.release.rawValue, result.buffer, 0, nil, 0) } }
        let bytes = result.len == 0 || result.data == nil ? Data() : Data(bytes: result.data, count: result.len)
        guard result.status == Status.ok else {
            throw BridgeError(status: result.status, body: bytes, revision: result.revision)
        }
        return CodeOutput(bytes: bytes, project: result.project, revision: result.revision)
    }

    /// `call`, with a refusal mapped to `CodeFailure` where one fits (`CodeFailure.from`).
    static func run(_ action: CodeAction, project: UInt64 = 0, revision: UInt64 = 0, json: Data? = nil) throws -> CodeOutput {
        do { return try call(action, project: project, revision: revision, json: json) }
        catch let error as BridgeError { throw CodeFailure.from(error) }
    }

    static func encode<T: Encodable>(_ value: T) throws -> Data {
        do { return try JSONEncoder().encode(value) }
        catch { throw BridgeError(status: Status.invalid, message: "unencodable request") }
    }
}
