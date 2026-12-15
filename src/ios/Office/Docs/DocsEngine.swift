import Foundation
import SenkoDocs

/// One WordCraft document in `libsenko_core` (`wd_call`, see src/shared/core/include/senko_docs.h;
/// Android: DocsEngine.kt). The agent tool (`senko-docs`) uses it through DocsEngineCore (D3); the
/// editors move onto it in D2.
///
/// Threading: never call `wd_call` on the main thread. The core runs every call, `WD_RELEASE`
/// included, on one worker thread behind one lock, so even a short call waits behind a long one
/// (a PDF save, a 128 MiB open) on any document. Every call therefore runs on `queue`, one serial
/// background queue shared by all documents, and `perform` traps when it runs anywhere else.
/// Callers just `await`. The work runs at default QoS, the core worker's own, so a
/// user-initiated caller never blocks a thread on a lower-QoS one (a priority inversion).
///
/// Fonts: before the first document is created or opened, the queue feeds WordCraft the host's
/// font files once per process (`DocsFontFeed`, design §7.2), so layout never waits on the main
/// thread for them and every document sees the same faces.
public final class DocsEngine: @unchecked Sendable {
    public struct Output: Sendable {
        public let bytes: Data
        public let revision: UInt64
        public func json() throws -> Any { try JSONSerialization.jsonObject(with: bytes) }
    }

    public struct Saved: Sendable {
        public let format: String
        /// The open's warnings, then this save's.
        public let warnings: [String]
        /// Saved encrypted with the document's password (only a .docx of a protected document).
        public let encrypted: Bool
        public let bytes: Data
    }

    /// An area of a page drawn as premultiplied RGBA, row by row.
    public struct Raster: Sendable {
        public let page: Int
        public let pages: Int
        public let width: Int
        public let height: Int
        public let premultiplied: Bool
        public let pixels: Data
    }

    public struct BridgeError: Error, Equatable, Sendable {
        public let status: UInt32
        /// The engine's error code (`invalid`, `stale`, `limit`, `broken`, `encrypted`,
        /// `unsupported`, `unreadable`, `blocked`, `engine`), or "" when none came back.
        public let code: String
        public let message: String
        /// For `stale_ids`: the ids that aren't current, in op order, each once.
        public var ids: [String] = []
    }

    /// `WD_PREPARE_AGENT_EDIT`'s answer: the summary JSON (`{"revision","blocks","plainText",
    /// "changed"}`) and the .docx to persist before `commitEdit`.
    public struct PreparedEdit: Sendable {
        public let summary: Data
        public let docx: Data
    }

    /// What `save(as:)` writes.
    public static let saveFormats = ["docx", "pdf", "md", "odt", "rtf", "html", "txt"]

    /// The one queue every `wd_call` runs on. Work goes to it only through `submit`.
    static let queue: DispatchQueue = {
        let queue = DispatchQueue(label: "com.usesenko.docs.core", qos: .default)
        queue.setSpecific(key: queueKey, value: ())
        return queue
    }()
    private static let queueKey = DispatchSpecificKey<Void>()

    /// Whether the caller is running on `queue`; `perform` traps when it isn't.
    static var isOnQueue: Bool { DispatchQueue.getSpecific(key: queueKey) != nil }

    #if DEBUG
    /// How many documents `deinit` closed, and the QoS class the last close ran at. Read and
    /// written only on `queue`. A test hook, so it exists only in Debug builds.
    nonisolated(unsafe) static var closedOnDrop: (count: Int, qos: UInt32) = (0, 0)
    #endif

    /// The font feed's report once it ran. Read and written only on `queue`.
    nonisolated(unsafe) private static var fed: DocsFontFeed.Report?

    /// Read and written only on `queue`.
    private var session: UInt64
    /// What the host shows before overwriting the file (a .doc saved as .docx, a password).
    public let openWarnings: [String]
    /// Opened with a password; a .docx save keeps it.
    public let encrypted: Bool

    /// A blank document.
    public init() async throws {
        let made = try await Self.onQueue {
            Self.feedFontsOnce()
            let made = try Self.perform(WD_CREATE)
            return try Self.adopt(made)
        }
        session = made.0
        openWarnings = made.1
        encrypted = made.2
    }

    /// Opens file bytes. `name` (1 to 240 UTF-8 bytes, no slashes) picks the format by its
    /// extension; `password` opens a password-protected Word document.
    public init(name: String, file: Data, password: String? = nil) async throws {
        let encoded = Data(name.utf8)
        let secret = Data((password ?? "").utf8)
        guard !encoded.isEmpty, encoded.count <= 240 else {
            throw BridgeError(status: UInt32(WD_INVALID), code: "invalid", message: "Use a file name of 1 to 240 bytes.")
        }
        guard secret.count <= 1020 else {
            throw BridgeError(status: UInt32(WD_INVALID), code: "invalid", message: "Use a password of at most 1020 bytes.")
        }
        var packet = Data(capacity: 4 + encoded.count + secret.count + file.count)
        packet.append(contentsOf: [UInt8(encoded.count & 0xFF), UInt8(encoded.count >> 8)])
        packet.append(encoded)
        packet.append(contentsOf: [UInt8(secret.count & 0xFF), UInt8(secret.count >> 8)])
        packet.append(secret)
        packet.append(file)
        let made = try await Self.onQueue { [packet] in
            Self.feedFontsOnce()
            return try Self.adopt(try Self.perform(WD_OPEN, packet))
        }
        session = made.0
        openWarnings = made.1
        encrypted = made.2
    }

    /// `WD_CREATE`/`WD_OPEN`'s answer, `{warnings, encrypted}`. An answer that can't be read
    /// closes the session and fails as `engine`, never as a file without warnings.
    private static func adopt(_ made: (output: Output, session: UInt64)) throws -> (UInt64, [String], Bool) {
        struct Opened: Decodable {
            let warnings: [String]
            let encrypted: Bool
        }
        guard let opened = try? JSONDecoder().decode(Opened.self, from: made.output.bytes) else {
            _ = try? perform(WD_CLOSE, id: made.session)
            throw BridgeError(status: UInt32(WD_ENGINE), code: "engine", message: "Invalid open metadata.")
        }
        return (made.session, opened.warnings, opened.encrypted)
    }

    deinit {
        let session = session
        guard session != 0 else { return }
        Self.submit {
            _ = try? Self.perform(WD_CLOSE, id: session)
            #if DEBUG
            Self.closedOnDrop = (Self.closedOnDrop.count + 1, qos_class_self().rawValue)
            #endif
        }
    }

    /// Closes the document. Later calls fail with `WD_HANDLE`.
    public func close() async throws {
        try await Self.onQueue { [self] in
            guard session != 0 else { return }
            _ = try Self.perform(WD_CLOSE, id: session)
            session = 0
        }
    }

    /// `{"id","params"}` at the current revision -> `{"result","revision","requests"}`.
    public func run(_ json: Data, revision: UInt64) async throws -> Output { try await call(WD_RUN, revision: revision, json) }
    /// `[{"id","params"},...]`, all or nothing, one undo step ("Senko Edit") -> `{"results","revision"}`.
    public func edit(_ json: Data, revision: UInt64) async throws -> Output { try await call(WD_EDIT, revision: revision, json) }
    /// As `edit`; `bytes` is the .docx to persist before `commitEdit` (or `cancelEdit`).
    public func prepareEdit(_ json: Data, revision: UInt64) async throws -> Output { try await call(WD_PREPARE_EDIT, revision: revision, json) }
    public func commitEdit(revision: UInt64) async throws -> Output { try await call(WD_COMMIT_EDIT, revision: revision) }
    public func cancelEdit() async throws { _ = try await call(WD_CANCEL_EDIT) }
    /// A page's display list (0-based): `{"page","pages","number","width","height","items"}` in points.
    public func page(_ index: Int) async throws -> Output {
        try await call(WD_PAGE, try JSONSerialization.data(withJSONObject: ["page": index]))
    }
    /// `{"page","x","y","story"?}` -> `{"pos"}`, or `{"pos","pageHint"?}` -> `{"caret"}`.
    public func hit(_ json: Data) async throws -> Output { try await call(WD_HIT, json) }
    public func inspect() async throws -> Output { try await call(WD_INSPECT) }
    public func commands() async throws -> Output { try await call(WD_COMMANDS) }

    // MARK: The AI actions (WD_READ_BLOCKS..WD_DRAFT_TEXT, 17-26; contracts in senko_docs.h)

    /// The body with block ids: `{"format","content","ids","next"?}`; `content` is the agent's
    /// Markdown (`format` "markdown") or `{"blocks":[{"id","block"}]}` ("json"), whole blocks up to
    /// the core's limit, `next` the first block left out. `blocks` picks some; `from` starts at a block.
    public func readBlocks(format: String = "markdown", blocks: [String]? = nil, from: String? = nil) async throws -> Output {
        var request: [String: Any] = ["format": format]
        if let blocks { request["blocks"] = blocks }
        if let from { request["from"] = from }
        return try await call(WD_READ_BLOCKS, try JSONSerialization.data(withJSONObject: request))
    }

    /// `{"blocks":[{"id","type","style"?,"list"?,"text"}],"plainText"}`.
    public func outline() async throws -> Output { try await call(WD_OUTLINE) }

    /// As `agentEdit`, prepared: persist `docx`, then `commitEdit` (or `cancelEdit`).
    public func prepareAgentEdit(ops: Data, revision: UInt64) async throws -> PreparedEdit {
        let (summary, docx) = try await packet(WD_PREPARE_AGENT_EDIT, ops, revision: revision, what: "prepared edit")
        return PreparedEdit(summary: summary, docx: docx)
    }

    /// The body's Markdown export.
    public func markdown() async throws -> String { String(decoding: try await call(WD_MARKDOWN).bytes, as: UTF8.self) }

    /// The body becomes the imported Markdown -> `{"revision","blocks","plainText"}`.
    public func setMarkdown(_ markdown: String, revision: UInt64) async throws -> Output {
        try await call(WD_SET_MARKDOWN, revision: revision, Data(markdown.utf8))
    }

    // MARK: Ask Senko's one Undo per message (WD_HISTORY_MARK..WD_HISTORY_UNMARK, 29-31)

    /// `WD_HISTORY_MARK`: remembers where the undo history stands (Senko's first change of a
    /// message). Changes nothing; returns the revision. Stale while an edit is prepared.
    public func historyMark() async throws -> Int {
        Self.revision(of: try await call(WD_HISTORY_MARK))
    }

    /// `WD_HISTORY_SQUASH`: at `expected` (the revision after Senko's last change), every undo step
    /// since the mark becomes one step named `label`, back to the marked document; redo is cleared
    /// and the mark used up. Returns the revision, one higher when a step was folded. No mark is
    /// `invalid`; a prepared edit or another revision is `stale`, and keeps the mark.
    public func historySquash(expected: Int, label: String = "Senko Edit") async throws -> Int {
        let request = try JSONSerialization.data(withJSONObject: ["expected": expected, "label": label])
        return Self.revision(of: try await call(WD_HISTORY_SQUASH, request))
    }

    /// `WD_HISTORY_UNMARK`: drops the mark, if any, leaving each change its own undo step.
    public func historyUnmark() async throws {
        _ = try await call(WD_HISTORY_UNMARK)
    }

    private static func revision(of output: Output) -> Int {
        ((try? output.json() as? [String: Any])?["revision"] as? NSNumber)?.intValue ?? Int(output.revision)
    }

    /// Any action on this document with its raw input, for the conformance replay of
    /// senko-core-abi-cases.json's `ai` list (whose steps carry the bytes as the Rust test sent them).
    func raw(_ action: Int, revision: UInt64, _ input: Data) async throws -> Output {
        try await call(action, revision: revision, input.isEmpty ? nil : input)
    }

    /// A sessionless action (`WD_PARSE_MARKDOWN`, `WD_DRAFT_TEXT`) with its raw input.
    static func raw(_ action: Int, _ input: Data) async throws -> Output {
        try await onQueue { try perform(action, input).output }
    }

    /// An area of page `page` (in points from its top left) drawn at `scale` pixels per point,
    /// at most 4,194,304 pixels.
    public func raster(page: Int, x: Double, y: Double, width: Double, height: Double, scale: Double) async throws -> Raster {
        let request = try JSONSerialization.data(withJSONObject: [
            "page": page, "raster": ["x": x, "y": y, "width": width, "height": height, "scale": scale],
        ])
        let (meta, pixels) = try await packet(WD_PAGE, request, what: "raster")
        struct Meta: Decodable {
            let page, pages, width, height: Int
            let format: String
            let premultiplied: Bool
        }
        guard let info = try? JSONDecoder().decode(Meta.self, from: meta), info.format == "rgba8",
              pixels.count == info.width * info.height * 4 else {
            throw BridgeError(status: UInt32(WD_ENGINE), code: "engine", message: "Invalid raster metadata.")
        }
        return Raster(page: info.page, pages: info.pages, width: info.width, height: info.height, premultiplied: info.premultiplied, pixels: pixels)
    }

    /// `docx`, `pdf`, `md`, `odt`, `rtf`, `html` or `txt` (`saveFormats`).
    public func save(as format: String) async throws -> Saved {
        let (meta, bytes) = try await packet(WD_SAVE_AS, Data(format.utf8), what: "save")
        struct Meta: Decodable {
            let format: String
            let warnings: [String]
            let encrypted: Bool
        }
        guard let info = try? JSONDecoder().decode(Meta.self, from: meta) else {
            throw BridgeError(status: UInt32(WD_ENGINE), code: "engine", message: "Invalid save metadata.")
        }
        return Saved(format: info.format, warnings: info.warnings, encrypted: info.encrypted, bytes: bytes)
    }

    /// Adds a font file's faces (TTF, OTF, TTC; at most 64 MiB, 192 MiB in all) for the rest of
    /// the process, and returns how many were new. Open documents lay out again.
    public static func addFont(_ file: Data) async throws -> Int {
        try await onQueue { try addFontHere(file) }
    }

    public static func version() async throws -> Output {
        try await onQueue { try perform(WD_VERSION).output }
    }

    /// The font feed's measurements, feeding first if no document did yet.
    public static func fontFeed() async throws -> DocsFontFeed.Report {
        try await onQueue { feedFontsOnce() }
    }

    /// What `WD_FONT_NEEDS` answers: the ISO 15924 codes of the scripts the document's text uses
    /// that no loaded face covers, and the run languages they appear in.
    public struct FontNeeds: Sendable, Decodable {
        public struct Script: Sendable, Decodable {
            public let script: String
            public let chars: Int
        }
        public let scripts: [Script]
        public let languages: [String]
    }

    public func fontNeeds() async throws -> FontNeeds {
        let out = try await call(WD_FONT_NEEDS)
        guard let needs = try? JSONDecoder().decode(FontNeeds.self, from: out.bytes) else {
            throw BridgeError(status: UInt32(WD_ENGINE), code: "engine", message: "Invalid font needs.")
        }
        return needs
    }

    /// Fonts on demand (D2 gate a): feeds the scripts this document needs that no fed font covers,
    /// choosing CJK by the document's languages, then the user's. nil when nothing was missing.
    /// Open documents lay out again with what was added, so the caller draws again.
    @discardableResult
    public func feedMissingFonts() async throws -> DocsFontFeed.Report? {
        let needs = try await fontNeeds()
        guard !needs.scripts.isEmpty else { return nil }
        let languages = needs.languages + Locale.preferredLanguages
        return try await Self.onQueue {
            DocsFontFeed.feedScripts(needs.scripts.map(\.script), languages: languages) { try Self.addFontHere($0) }
        }
    }

    /// Takes the cold start off the first open (D2 gate c): feeds the fonts, then lays out and draws
    /// a small blank document once, so WordCraft's first layout, shaping and raster caches are
    /// warm. Runs on the Docs queue; the caller doesn't wait for it on the main thread.
    public static func warmUp() async {
        guard let engine = try? await DocsEngine() else { return }
        _ = try? await engine.run(Data(#"{"id":"text.insert","params":{"text":"Senko"}}"#.utf8), revision: 1)
        _ = try? await engine.raster(page: 0, x: 0, y: 0, width: 128, height: 64, scale: 1)
        try? await engine.close()
    }

    /// Feeds the host's fonts the first time it runs in the process; on `queue` only.
    @discardableResult
    private static func feedFontsOnce() -> DocsFontFeed.Report {
        precondition(isOnQueue, "the font feed runs on DocsEngine.queue")
        if let fed { return fed }
        // The user's languages first: they pick CJK faces and mark typed text (Senko patch 0003).
        if let languages = try? JSONSerialization.data(withJSONObject: Array(Locale.preferredLanguages.prefix(32))) {
            _ = try? perform(WD_SET_LANGUAGES, languages)
        }
        let report = DocsFontFeed.feed { try addFontHere($0) }
        fed = report
        return report
    }

    private static func addFontHere(_ file: Data) throws -> Int {
        let added = try perform(WD_ADD_FONT, file).output.bytes
        guard let faces = (try? JSONSerialization.jsonObject(with: added) as? [String: Any])?["faces"] as? Int else {
            throw BridgeError(status: UInt32(WD_ENGINE), code: "engine", message: "Invalid font answer.")
        }
        return faces
    }

    /// Runs `work` on `queue`, at default QoS whatever the caller's, and returns its result.
    static func onQueue<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            submit { continuation.resume(with: Result(catching: work)) }
        }
    }

    /// The one way work reaches `queue`: asynchronously, at enforced default QoS, the core
    /// worker's own.
    private static func submit(_ work: @escaping @Sendable () -> Void) {
        queue.async(qos: .default, flags: .enforceQoS, execute: work)
    }

    private func call(_ action: Int, revision: UInt64 = 0, _ input: Data? = nil) async throws -> Output {
        try await Self.onQueue { [self] in try Self.perform(action, id: session, revision: revision, input).output }
    }

    /// An answer that starts with a u32 little-endian metadata length and the metadata JSON, then
    /// the payload (`WD_SAVE_AS`, a raster `WD_PAGE`). Split on `queue`.
    private func packet(_ action: Int, _ input: Data, revision: UInt64 = 0, what: String) async throws -> (Data, Data) {
        try await Self.onQueue { [self] in
            let bytes = try Self.perform(action, id: session, revision: revision, input).output.bytes
            guard bytes.count >= 4 else { throw BridgeError(status: UInt32(WD_ENGINE), code: "engine", message: "Incomplete \(what).") }
            let length = bytes.prefix(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
            let start = bytes.startIndex + 4
            guard length <= bytes.count - 4 else {
                throw BridgeError(status: UInt32(WD_ENGINE), code: "engine", message: "Invalid \(what) metadata.")
            }
            return (bytes.subdata(in: start..<start + length), bytes.subdata(in: start + length..<bytes.endIndex))
        }
    }

    /// The only caller of `wd_call`. It copies the result out, then releases the core's buffer.
    private static func perform(_ action: Int, id: UInt64 = 0, revision: UInt64 = 0, _ input: Data? = nil) throws -> (output: Output, session: UInt64) {
        precondition(isOnQueue, "wd_call must run on DocsEngine.queue")
        let result: WdResult
        if let input, !input.isEmpty {
            result = input.withUnsafeBytes { wd_call(UInt32(action), id, revision, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        } else {
            result = wd_call(UInt32(action), id, revision, nil, 0)
        }
        defer { if result.buffer != 0 { _ = wd_call(UInt32(WD_RELEASE), result.buffer, 0, nil, 0) } }
        let bytes = result.len == 0 ? Data() : Data(bytes: result.data, count: result.len)
        guard result.status == UInt32(WD_OK) else {
            let info = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
            throw BridgeError(status: result.status, code: info?["code"] as? String ?? "", message: info?["message"] as? String ?? "",
                              ids: info?["ids"] as? [String] ?? [])
        }
        return (Output(bytes: bytes, revision: result.revision), result.session)
    }
}
