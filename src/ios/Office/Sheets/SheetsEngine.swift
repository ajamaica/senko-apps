import Foundation
import SenkoSheets

/// One GridCraft workbook in `libsenko_core` (`ss_call`, see src/shared/core/include/senko_sheets.h).
///
/// Threading: never call `ss_call` on the main thread. The core runs every call, `SS_RELEASE`
/// included, on one worker thread behind one lock, so even a short call waits behind a long one
/// (a PDF save, a 128 MiB open) on any session. Every call therefore runs on `queue`, one serial
/// background queue shared by all workbooks, and `perform` traps when it runs anywhere else.
/// Callers just `await`. The work runs at default QoS, the core worker's own, so a
/// user-initiated caller never blocks a thread on a lower-QoS one (a priority inversion).
public final class SheetsEngine: @unchecked Sendable {
    public struct Output: Sendable {
        public let bytes: Data
        public let revision: UInt64
        /// The answer's bytes; for `agent`, its UTF-8 JSON reply (src/shared/sheets/agent.md).
        public var data: Data { bytes }
        public func json() throws -> Any { try JSONSerialization.jsonObject(with: bytes) }
    }

    public struct Saved: Sendable {
        public let format: String
        /// The open's warnings, then this save's (src/shared/sheets/warnings.md).
        public let sheetWarnings: [SheetWarning]
        public let bytes: Data
        /// A PDF's page count; `nil` for the other formats.
        public var pages: Int?
        /// The R2 strings (`SheetWarning.messages`).
        public var warnings: [String] { sheetWarnings.messages }
    }

    public struct BridgeError: Error, Equatable, Sendable {
        public let status: UInt32
        /// The engine's error code (`invalid`, `stale`, `limit`, `broken`, `encrypted`,
        /// `unsupported`, `unreadable`, `blocked`, `engine`), or "" when none came back.
        public let code: String
        public let message: String
        /// For a refused sheet name, the rule it broke: `empty`, `too_long`, `invalid_char`,
        /// `apostrophe`, `reserved` or `duplicate` (editing-commands.md). `nil` otherwise.
        public var reason: String? = nil
    }

    /// The one queue every `ss_call` runs on. Work goes to it only through `submit`.
    static let queue: DispatchQueue = {
        let queue = DispatchQueue(label: "com.usesenko.sheets.core", qos: .default)
        queue.setSpecific(key: queueKey, value: ())
        return queue
    }()
    private static let queueKey = DispatchSpecificKey<Void>()

    /// Whether the caller is running on `queue`; `perform` traps when it isn't.
    static var isOnQueue: Bool { DispatchQueue.getSpecific(key: queueKey) != nil }

    #if DEBUG
    /// How many workbooks `deinit` closed, and the QoS class the last close ran at. Read and
    /// written only on `queue`; the tests check that a dropped workbook is closed at default QoS.
    /// A test hook, so it exists only in Debug builds.
    nonisolated(unsafe) static var closedOnDrop: (count: Int, qos: UInt32) = (0, 0)
    #endif

    /// Read and written only on `queue`.
    private var session: UInt64
    /// What the open kept without running, or what a save would drop or change.
    public let openSheetWarnings: [SheetWarning]
    /// The R2 strings (`SheetWarning.messages`).
    public var openWarnings: [String] { openSheetWarnings.messages }

    /// A blank workbook.
    public init() async throws {
        session = try await Self.onQueue { try Self.perform(SS_CREATE).session }
        openSheetWarnings = []
    }

    /// Opens file bytes. `name` (1 to 240 UTF-8 bytes, no slashes) picks the format when the bytes don't.
    public init(name: String, file: Data) async throws {
        let encoded = Data(name.utf8)
        guard !encoded.isEmpty, encoded.count <= 240 else {
            throw BridgeError(status: UInt32(SS_INVALID), code: "invalid", message: "Use a file name of 1 to 240 bytes.")
        }
        var packet = Data([UInt8(encoded.count & 0xFF), UInt8(encoded.count >> 8)])
        packet.append(encoded)
        packet.append(file)
        // The warnings decide what a save would lose, so an answer without readable ones fails
        // the open (and closes the session) rather than passing as a file without warnings.
        let opened = try await Self.onQueue { [packet] in
            let made = try Self.perform(SS_OPEN, packet)
            do {
                return (made.session, try Self.decodeOpenWarnings(from: made.output.bytes))
            } catch {
                _ = try? Self.perform(SS_CLOSE, id: made.session)
                throw error
            }
        }
        session = opened.0
        openSheetWarnings = opened.1
    }

    /// `SS_OPEN`'s warnings. Throws `engine` ("Invalid open metadata.") when they can't be read.
    static func decodeOpenWarnings(from bytes: Data) throws -> [SheetWarning] {
        do {
            return try JSONDecoder().decode(Warnings.self, from: bytes).warnings
        } catch {
            throw BridgeError(status: UInt32(SS_ENGINE), code: "engine", message: "Invalid open metadata.")
        }
    }

    /// `SS_OPEN`'s answer and `SS_SAVE_AS`'s metadata.
    private struct Warnings: Decodable {
        let warnings: [SheetWarning]
        let format: String?
        let pages: Int?
    }

    deinit {
        let session = session
        guard session != 0 else { return }
        Self.submit {
            _ = try? Self.perform(SS_CLOSE, id: session)
            #if DEBUG
            Self.closedOnDrop = (Self.closedOnDrop.count + 1, qos_class_self().rawValue)
            #endif
        }
    }

    /// Closes the workbook. Later calls fail with `SS_HANDLE`.
    public func close() async throws {
        try await Self.onQueue { [self] in
            guard session != 0 else { return }
            _ = try Self.perform(SS_CLOSE, id: session)
            session = 0
        }
    }

    public func run(_ json: Data, revision: UInt64) async throws -> Output { try await call(SS_RUN, revision: revision, json) }
    public func edit(_ json: Data, revision: UInt64) async throws -> Output { try await call(SS_EDIT, revision: revision, json) }
    public func prepareEdit(_ json: Data, revision: UInt64) async throws -> Output { try await call(SS_PREPARE_EDIT, revision: revision, json) }
    /// The chat agent's queries (`SS_AGENT`): `{"op":"outline"}`, `{"op":"read",…}`,
    /// `{"op":"check_edit","commands":[…]}` or `{"op":"summarize","before":N}`. No revision
    /// check; `Output.data` is the JSON reply (src/shared/sheets/agent.md).
    public func agent(_ request: Data) async throws -> Output { try await call(SS_AGENT, request) }
    /// `{"revision","results"}`: the prepared batch's per-command results.
    public func commitEdit(revision: UInt64) async throws -> Output { try await call(SS_COMMIT_EDIT, revision: revision) }
    public func cancelEdit() async throws { _ = try await call(SS_CANCEL_EDIT) }
    public func viewport(_ json: Data) async throws -> Output { try await call(SS_VIEWPORT, json) }
    /// `SS_LAYOUT`'s raw answer: `{"sheet"?}`, or `nil` for the active sheet.
    public func layoutJSON(_ json: Data? = nil) async throws -> Output { try await call(SS_LAYOUT, json) }
    /// One chart as a display list (`SS_CHART_RENDER`): `{"sheet"?,"chart","width","height",
    /// "scale"?,"appearance"?}`, with `chart` an id from the layout's `charts`. Reads only; the
    /// items are in points (senko_sheets.h).
    public func chartRender(_ request: Data) async throws -> Output { try await call(SS_CHART_RENDER, request) }
    public func inspect() async throws -> Output { try await call(SS_INSPECT) }
    public func commands() async throws -> Output { try await call(SS_COMMANDS) }
    public func setLocale(_ json: Data) async throws { _ = try await call(SS_SET_LOCALE, json) }

    /// A rectangle of cells with their styles and sizes (at most 10,000 cells), decoded on the
    /// Sheets queue.
    public func viewport(_ request: SheetViewport.Request) async throws -> SheetViewport {
        let input = try JSONEncoder().encode(request)
        return try await decoded(SheetViewport.self, SS_VIEWPORT, input)
    }

    /// A sheet's geometry for a virtualized grid (`nil`: the active sheet), decoded on the Sheets queue.
    public func layout(sheet: Int? = nil) async throws -> SheetLayout {
        let input = try sheet.map { try JSONSerialization.data(withJSONObject: ["sheet": $0]) }
        return try await decoded(SheetLayout.self, SS_LAYOUT, input)
    }

    /// The sheet tabs (from `SS_INSPECT`), decoded on the Sheets queue.
    public func sheets() async throws -> SheetList {
        try await decoded(SheetList.self, SS_INSPECT, nil)
    }

    /// `xlsx`, `xlsm`, `csv`, `tsv` or `pdf`.
    /// `format` is `xlsx`, `xlsm`, `csv`, `tsv` or `pdf`, or a PDF's options as JSON:
    /// `{"format":"pdf","sheet"?,"sheets"?,"range"?,"fit"?,"orientation"?,"paper"?}`
    /// (senko_sheets.h, SS_SAVE_AS).
    public func save(as format: String) async throws -> Saved {
        let bytes = try await call(SS_SAVE_AS, Data(format.utf8)).bytes
        guard bytes.count >= 4 else { throw BridgeError(status: UInt32(SS_ENGINE), code: "engine", message: "Incomplete save.") }
        let length = bytes.prefix(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
        let start = bytes.startIndex + 4
        guard length <= bytes.count - 4,
              let meta = try? JSONDecoder().decode(Warnings.self, from: bytes.subdata(in: start..<start + length)) else {
            throw BridgeError(status: UInt32(SS_ENGINE), code: "engine", message: "Invalid save metadata.")
        }
        return Saved(format: meta.format ?? format, sheetWarnings: meta.warnings, bytes: bytes.subdata(in: start + length..<bytes.endIndex), pages: meta.pages)
    }

    /// Stateless number formatting (`SS_FORMAT`), for previews and conformance tests.
    public static func format(_ json: Data) async throws -> Output {
        try await onQueue { try perform(SS_FORMAT, json).output }
    }

    public static func version() async throws -> Output {
        try await onQueue { try perform(SS_VERSION).output }
    }

    /// Runs `work` on `queue`, at default QoS whatever the caller's, and returns its result.
    static func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            submit { continuation.resume(with: Result(catching: work)) }
        }
    }

    /// The one way work reaches `queue`: asynchronously, at enforced default QoS, the core
    /// worker's own. GCD would otherwise carry the submitter's QoS (user-initiated from the main
    /// thread) into the block, which then blocks on the default-QoS worker.
    private static func submit(_ work: @escaping @Sendable () -> Void) {
        queue.async(qos: .default, flags: .enforceQoS, execute: work)
    }

    private func call(_ action: Int, revision: UInt64 = 0, _ input: Data? = nil) async throws -> Output {
        try await Self.onQueue { [self] in try Self.perform(action, id: session, revision: revision, input).output }
    }

    /// Calls `action` and decodes its answer on `queue`, so a large viewport never decodes on
    /// the caller's thread (the main thread included). A malformed answer throws `engine`.
    private func decoded<T: Decodable & Sendable>(_ type: T.Type, _ action: Int, _ input: Data?) async throws -> T {
        try await Self.onQueue { [self] in
            let bytes = try Self.perform(action, id: session, input).output.bytes
            do {
                return try JSONDecoder().decode(T.self, from: bytes)
            } catch {
                throw BridgeError(status: UInt32(SS_ENGINE), code: "engine", message: "Unreadable answer: \(error)")
            }
        }
    }

    /// The only caller of `ss_call`. It copies the result out, then releases the core's buffer.
    private static func perform(_ action: Int, id: UInt64 = 0, revision: UInt64 = 0, _ input: Data? = nil) throws -> (output: Output, session: UInt64) {
        precondition(isOnQueue, "ss_call must run on SheetsEngine.queue")
        let result: SsResult
        if let input, !input.isEmpty {
            result = input.withUnsafeBytes { ss_call(UInt32(action), id, revision, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        } else {
            result = ss_call(UInt32(action), id, revision, nil, 0)
        }
        defer { if result.buffer != 0 { _ = ss_call(UInt32(SS_RELEASE), result.buffer, 0, nil, 0) } }
        let bytes = result.len == 0 ? Data() : Data(bytes: result.data, count: result.len)
        guard result.status == UInt32(SS_OK) else {
            let info = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
            throw BridgeError(status: result.status, code: info?["code"] as? String ?? "",
                              message: info?["message"] as? String ?? "", reason: info?["reason"] as? String)
        }
        return (Output(bytes: bytes, revision: result.revision), result.session)
    }
}
