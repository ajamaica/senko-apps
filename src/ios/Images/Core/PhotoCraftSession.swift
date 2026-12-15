import Foundation
import SenkoImages

/// Bytes-only PhotoCraft ownership. Invoke on a worker, never the UI thread.
public final class PhotoCraftSession {
    public struct Output: Sendable {
        public let bytes: Data
        public let width: UInt32
        public let height: UInt32
        public let revision: UInt64
    }
    public struct BridgeError: Error {
        public let code: UInt32
        public let message: String
    }
    private let lock = NSLock()
    private var id: UInt64

    public init(bytes: Data, native: Bool = false) throws {
        let result = bytes.withUnsafeBytes {
            si_call(native ? UInt32(SI_OPEN) : UInt32(SI_IMPORT), 0, 0,
                    $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        _ = try Self.consume(result)
        id = result.session
    }

    public init(createJSON: Data) throws {
        let result = createJSON.withUnsafeBytes {
            si_call(UInt32(SI_CREATE), 0, 0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        _ = try Self.consume(result)
        id = result.session
    }

    public init(file: Data, name: String) throws {
        let encoded = Data(name.utf8)
        guard !encoded.isEmpty, encoded.count <= 240 else {
            throw BridgeError(code: 1, message: "Choose a shorter file name.")
        }
        var packet = Data([UInt8(encoded.count & 255), UInt8(encoded.count >> 8)])
        packet.append(encoded)
        packet.append(file)
        let result = packet.withUnsafeBytes {
            si_call(UInt32(SI_IMPORT_FILE), 0, 0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count)
        }
        _ = try Self.consume(result)
        id = result.session
    }

    deinit { if id != 0 { _ = si_call(UInt32(SI_CLOSE), id, 0, nil, 0) } }

    public func close() throws {
        lock.lock()
        defer { lock.unlock() }
        _ = try Self.consume(si_call(UInt32(SI_CLOSE), id, 0, nil, 0))
        id = 0
    }

    public func apply(json: String, expectedRevision: UInt64) throws -> Output {
        try call(UInt32(SI_APPLY), revision: expectedRevision, bytes: Data(json.utf8))
    }
    public func place(file: Data, name: String, expectedRevision: UInt64, prepared: Bool = false) throws -> Output {
        let encoded = Data(name.utf8)
        guard !encoded.isEmpty, encoded.count <= 240 else { throw BridgeError(code:1, message:"Choose a shorter file name.") }
        var packet = Data([UInt8(encoded.count & 255), UInt8(encoded.count >> 8)])
        packet.append(encoded); packet.append(file)
        return try call(prepared ? UInt32(SI_PREPARE_PLACE) : UInt32(SI_PLACE_IMAGE), revision:expectedRevision, bytes:packet)
    }
    public func preview() throws -> Output { try call(UInt32(SI_PREVIEW)) }
    public func projectPreview() throws -> Output { try call(UInt32(SI_PROJECT_PREVIEW)) }
    /// RGBA of `steps` ([{id,params}], as for edits) staged privately at `revision`.
    /// Never commits; live revision, history and prepared edits stay unchanged.
    public func stagePreview(_ steps: [[String: Any]], revision: UInt64) throws -> Output {
        let json = try JSONSerialization.data(withJSONObject: steps)
        return try call(UInt32(SI_STAGE_PREVIEW), revision: revision, bytes: json)
    }
    /// RGBA of one layer (mask applied) alone on a transparent canvas, at most `size`
    /// (1...256) pixels on its longer side. Read-only: revision and history stay unchanged.
    public func layerThumbnail(layer: UInt64, size: Int) throws -> Output {
        try call(UInt32(SI_LAYER_THUMBNAIL), bytes: Data("{\"layer\":\(layer),\"size\":\(size)}".utf8))
    }
    /// SI_LAYER_PREVIEW: `layerThumbnail` with `steps` (a JSON array of `{id,params}`, only `image.adjustments.*` and
    /// `filter.*`, at most 16) applied to the small copy in a throwaway document (Adjust's look tiles). Read-only;
    /// `revision` is the live one.
    public func layerPreview(layer: UInt64, size: Int, steps: Data) throws -> Output {
        var body = Data("{\"layer\":\(layer),\"size\":\(size),\"steps\":".utf8)
        body.append(steps)
        body.append(Data("}".utf8))
        return try call(UInt32(SI_LAYER_PREVIEW), bytes: body)
    }
    /// SI_COMMIT_STEPS: `steps` (a JSON array of `{id,params}`) applied all or nothing at `expectedRevision` as one undo
    /// step labelled `label` (1...64 bytes, not "Senko Edit"). No agent policy, and Ask's History mark is not moved.
    /// Output bytes are the JSON `{revision, results, undoLabel}`.
    public func commitSteps(label: String, steps: Data, expectedRevision: UInt64) throws -> Output {
        var body = Data("{\"label\":".utf8)
        body.append(try JSONEncoder().encode(label))
        body.append(Data(",\"steps\":".utf8))
        body.append(steps)
        body.append(Data("}".utf8))
        return try call(UInt32(SI_COMMIT_STEPS), revision: expectedRevision, bytes: body)
    }
    public func saveNative() throws -> Output { try call(UInt32(SI_SAVE)) }
    public func exportPNG() throws -> Output { try call(UInt32(SI_EXPORT)) }
    public func inspect() throws -> Output { try call(UInt32(SI_INSPECT)) }
    public func inspectContents(json: Data) throws -> Output { try call(UInt32(SI_INSPECT_CONTENTS),bytes:json) }
    public func commands() throws -> Output { try call(UInt32(SI_COMMANDS)) }
    public func run(json: Data, expectedRevision: UInt64) throws -> Output {
        try call(UInt32(SI_RUN), revision: expectedRevision, bytes: json)
    }
    /// SI_EDIT: `[{id,params},...]` applied all or nothing and committed live as one "Senko Edit" undo step. The engine's
    /// agent policy checks every command (no ambient file access); host-only commands are refused. Output bytes are the
    /// JSON `{revision, results, undoLabel}`.
    public func edit(json: Data, expectedRevision: UInt64) throws -> Output {
        try call(UInt32(SI_EDIT), revision: expectedRevision, bytes: json)
    }
    public func prepareEdit(json: Data, expectedRevision: UInt64) throws -> Output {
        try call(UInt32(SI_PREPARE_EDIT), revision:expectedRevision, bytes:json)
    }
    public func commitEdit(expectedRevision: UInt64) throws -> Output { try call(UInt32(SI_COMMIT_EDIT), revision:expectedRevision) }
    public func cancelEdit() throws { _ = try call(UInt32(SI_CANCEL_EDIT)) }
    public struct Export: Sendable {
        public let bytes: Data
        public let warnings: [String]
        public let revision: UInt64
    }
    public func export(format: String) throws -> Export {
        let output = try call(UInt32(SI_EXPORT_AS), bytes: Data(format.utf8))
        guard output.bytes.count >= 4 else { throw BridgeError(code: 1, message: "Incomplete export.") }
        let header = output.bytes.prefix(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
        guard header <= output.bytes.count - 4,
              let info = try JSONSerialization.jsonObject(with: output.bytes.subdata(in: 4..<4 + header)) as? [String: Any],
              let warnings = info["warnings"] as? [String] else {
            throw BridgeError(code: 1, message: "Invalid export metadata.")
        }
        return Export(bytes: output.bytes.subdata(in: 4 + header..<output.bytes.count), warnings: warnings, revision: output.revision)
    }

    private func call(_ action: UInt32, revision: UInt64 = 0, bytes: Data = Data()) throws -> Output {
        lock.lock()
        defer { lock.unlock() }
        return try bytes.withUnsafeBytes {
            // For no-input calls pass NULL even if empty Data supplies a sentinel.
            try Self.consume(si_call(action, id, revision,
                bytes.isEmpty ? nil : $0.bindMemory(to: UInt8.self).baseAddress, $0.count))
        }
    }
    private static func consume(_ result: SiResult) throws -> Output {
        defer { if result.buffer != 0 { _ = si_call(UInt32(SI_RELEASE), result.buffer, 0, nil, 0) } }
        let bytes = result.len == 0 ? Data() : Data(bytes: result.data!, count: result.len)
        guard result.status == 0 else {
            throw BridgeError(code: result.status, message: String(data: bytes, encoding: .utf8) ?? "")
        }
        return Output(bytes: bytes, width: result.width, height: result.height, revision: result.revision)
    }
}
