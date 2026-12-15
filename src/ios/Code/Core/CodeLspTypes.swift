import Foundation

// The engine's language-server and no-server shapes (senko_code.h, "Language servers (SE_LSP_*)" and "No language
// server"), as the host reads them. Phase 5 runs every server on one of the person's build machines; the device has the
// engine's word completion and outline. Only the named fields are read: a result object is never kept or forwarded as
// it is. Android twin: code/core/CodeLspTypes.kt.

/// A catalogue row (`SE_LSP_SERVERS`): one server, the languages it serves, and the project's clients of it.
struct CodeLspServerRow: Decodable, Equatable, Sendable {
    struct Client: Decodable, Equatable, Sendable {
        let client: UInt64
        let state: CodeLspState
    }

    let server: String
    /// The server's own product name (not translated; never names an operating system).
    let displayName: String
    let languages: [String]
    /// Root markers present at the project's top (plain file names).
    let found: [String]
    let clients: [Client]

    private enum CodingKeys: String, CodingKey { case server, displayName, languages, found, clients }

    init(server: String, displayName: String, languages: [String], found: [String] = [], clients: [Client] = []) {
        self.server = server
        self.displayName = displayName
        self.languages = languages
        self.found = found
        self.clients = clients
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        server = try c.decode(String.self, forKey: .server)
        displayName = try c.decode(String.self, forKey: .displayName)
        languages = try c.decode([String].self, forKey: .languages)
        found = (try? c.decodeIfPresent([String].self, forKey: .found)) ?? []
        clients = (try? c.decodeIfPresent([Client].self, forKey: .clients)) ?? []
    }
}

/// A client's state (`SE_LSP_WAIT`'s `state` events, `SE_LSP_SERVERS`). Text in `indexing` is the server's: untrusted,
/// shown plain with hidden characters visible, never logged.
enum CodeLspState: Equatable, Sendable, Decodable {
    case starting
    case ready
    case indexing(title: String, percent: Int?)
    case restarting(attempt: Int)
    case stopped(CodeLspStop)

    var isRunning: Bool {
        if case .stopped = self { return false }
        return true
    }

    private enum CodingKeys: String, CodingKey { case state, title, percent, attempt, reason }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .state) {
        case "starting": self = .starting
        case "ready": self = .ready
        case "indexing":
            let percent = (try? c.decodeIfPresent(Double.self, forKey: .percent)).map { Int(min(max($0, 0), 100)) }
            self = .indexing(title: (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "", percent: percent)
        case "restarting": self = .restarting(attempt: (try? c.decodeIfPresent(Int.self, forKey: .attempt)) ?? 1)
        case "stopped": self = .stopped((try? c.decode(CodeLspStop.self, forKey: .reason)) ?? CodeLspStop(kind: "crashed"))
        default: self = .stopped(CodeLspStop(kind: "crashed"))
        }
    }
}

/// Why a client stopped. `code` is `machineUnreachable`'s detail code ("network", "hostKeyChanged", "badPath", "limit"
/// for "limit: …"); the English text `protocol` and `initializeFailed` carry is not kept (never shown, never logged).
struct CodeLspStop: Equatable, Sendable, Decodable {
    let kind: String
    var code: String? = nil

    init(kind: String, code: String? = nil) {
        self.kind = kind
        self.code = code
    }

    private enum CodingKeys: String, CodingKey { case kind, detail }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        if kind == "machineUnreachable", let text = try? c.decodeIfPresent(String.self, forKey: .detail) {
            // "limit: …" carries English after the code; only the code is kept.
            code = String(text.prefix { $0 != ":" })
        }
    }
}

/// One `SE_LSP_WAIT` event. A result's payload is kept as JSON (`CodeJSON`) until the request that asked for it reads
/// the named fields of its kind (`CodeLanguageService.request`); it is never logged or forwarded as it is.
enum CodeLspEvent: Equatable, Sendable, Decodable {
    case state(client: UInt64, server: String, machine: String?, state: CodeLspState)
    /// `report`: what changed them (the event's `source`/`version`, Phase 5 Task 10 fix round 1).
    case diagnostics(path: String, errors: Int, warnings: Int, report: CodeDiagnosticsReport)
    case result(client: UInt64, ticket: UInt64, revision: UInt64, stale: Bool, result: CodeJSON)
    case failed(ticket: UInt64)
    case other

    private enum CodingKeys: String, CodingKey { case type, client, server, host, state, path, errors, warnings, ticket, revision, stale, result, source, version }
    private struct Host: Decodable { struct Machine: Decodable { let id: String }; let machine: Machine? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "state":
            self = .state(client: try c.decode(UInt64.self, forKey: .client), server: try c.decode(String.self, forKey: .server),
                          machine: (try? c.decodeIfPresent(Host.self, forKey: .host))?.machine?.id,
                          state: try c.decode(CodeLspState.self, forKey: .state))
        case "diagnostics":
            let report: CodeDiagnosticsReport
            switch (try? c.decodeIfPresent(String.self, forKey: .source)) ?? nil {
            case "publish": report = .publish(version: (try? c.decodeIfPresent(UInt64.self, forKey: .version)) ?? nil)
            case "cleared": report = .cleared
            // "edit", or an engine that doesn't say: never counted as the server's report.
            default: report = .edit
            }
            self = .diagnostics(path: try c.decode(String.self, forKey: .path), errors: try c.decode(Int.self, forKey: .errors),
                                warnings: try c.decode(Int.self, forKey: .warnings), report: report)
        case "result":
            self = .result(client: try c.decode(UInt64.self, forKey: .client), ticket: try c.decode(UInt64.self, forKey: .ticket),
                           revision: try c.decode(UInt64.self, forKey: .revision),
                           stale: (try? c.decodeIfPresent(Bool.self, forKey: .stale)) ?? false,
                           result: (try? c.decodeIfPresent(CodeJSON.self, forKey: .result)) ?? .null)
        case "failed": self = .failed(ticket: try c.decode(UInt64.self, forKey: .ticket))
        default: self = .other
        }
    }
}

/// What changed a path's diagnostics (senko_code.h, the `diagnostics` event's `source` and `version`): a server's
/// publish, for the buffer revision `version` (nil: for a file not open in the engine); the engine moving its stored
/// ones for an edit; or a client stopping and its list going.
enum CodeDiagnosticsReport: Equatable, Sendable {
    case publish(version: UInt64?)
    case edit
    case cleared
}

/// `SE_LSP_WAIT`'s answer; an event that doesn't read is skipped, never the whole answer.
struct CodeLspWaitAnswer: Decodable, Sendable {
    let events: [CodeLspEvent]
    let more: Bool

    private enum CodingKeys: String, CodingKey { case events, more }
    private struct Lenient: Decodable {
        let event: CodeLspEvent?
        init(from decoder: Decoder) throws { event = try? CodeLspEvent(from: decoder) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        events = try c.decode([Lenient].self, forKey: .events).compactMap(\.event)
        more = (try? c.decodeIfPresent(Bool.self, forKey: .more)) ?? false
    }
}

/// What `SE_LSP_PLAN` answered: how the server would start on the machine, for the person's start card and server
/// sheet ONLY. It holds the machine's address, the mirror's path, the program's path, the whole command line and the
/// person's full machine `PATH`: it is never given to Senko, the model or a tool result, never logged and never in a
/// crash report. Printing it (`description`, `debugDescription`, a mirror) shows nothing of it. `raw` is the engine's
/// object exactly as answered: `SE_LSP_START` gets it back unchanged (the plan the card showed is the plan that runs).
struct CodeLspPlan: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let server: String
    let displayName: String
    let machineId: String
    let machineName: String
    /// `user@host:port`.
    let destination: String
    /// The mirror folder on the machine.
    let mirror: String
    /// The server program the machine's login shell found.
    let program: String
    /// The exact line the machine's login shell is given (it holds the full `PATH` too).
    let command: String
    /// The machine's login `PATH` as the server sees it: shown only on the person's request.
    let searchPath: String
    /// The plan object as the engine answered it (JSON).
    let raw: Data

    var description: String { "CodeLspPlan(redacted)" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }

    /// Reads `SE_LSP_PLAN`'s answer: the plan (typed, and raw for the start), its facts and the restart limit.
    static func answer(_ data: Data) throws -> (plan: CodeLspPlan, facts: [String], restartLimit: Int) {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let object = root["plan"] as? [String: Any],
              let raw = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]) else {
            throw CodeNative.BridgeError(status: CodeNative.Status.panic, message: "unreadable answer")
        }
        func text(_ key: String) throws -> String {
            guard let value = object[key] as? String else {
                throw CodeNative.BridgeError(status: CodeNative.Status.panic, message: "unreadable answer")
            }
            return value
        }
        let plan = CodeLspPlan(server: try text("server"), displayName: try text("displayName"), machineId: try text("machineId"),
                               machineName: try text("machineName"), destination: try text("destination"),
                               mirror: try text("mirror"), program: try text("program"), command: try text("command"),
                               searchPath: try text("searchPath"), raw: raw)
        let facts = (root["facts"] as? [Any])?.compactMap { $0 as? String } ?? []
        let limit = root["restartLimit"] as? Int ?? 3
        return (plan, facts, limit)
    }
}

/// `SE_WORD_COMPLETE`'s answer: words for the identifier before the caret, from open buffers only.
struct CodeWordCompletion: Decodable, Equatable, Sendable {
    struct Range: Decodable, Equatable, Sendable { let start: CodePos; let end: CodePos }
    struct Item: Decodable, Equatable, Sendable { let label: String }
    let prefix: String
    let range: Range
    let items: [Item]
    let incomplete: Bool
}

/// `SE_OUTLINE`'s answer (and the shape of a server's document symbols): the buffer's definitions, nested.
struct CodeOutline: Decodable, Equatable, Sendable {
    let available: Bool
    let symbols: [CodeOutlineSymbol]
    let truncated: Bool
}

struct CodeOutlineSymbol: Decodable, Equatable, Sendable, Identifiable {
    /// `{"line","character"}` (UTF-16), as LSP has it.
    struct Point: Codable, Equatable, Sendable {
        let line: UInt32
        let character: UInt32
        var pos: CodePos { CodePos(line: line, col: character) }
    }
    struct Range: Codable, Equatable, Sendable { let start: Point; let end: Point }

    /// The file's own text: plain, shown with hidden characters visible.
    let name: String
    let kind: Int
    let range: Range
    let selectionRange: Range
    let children: [CodeOutlineSymbol]

    var id: String { "\(selectionRange.start.line):\(selectionRange.start.character):\(name)" }

    private enum CodingKeys: String, CodingKey { case name, kind, range, selectionRange, children }

    init(name: String, kind: Int, range: Range, selectionRange: Range, children: [CodeOutlineSymbol] = []) {
        self.name = name
        self.kind = kind
        self.range = range
        self.selectionRange = selectionRange
        self.children = children
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        kind = (try? c.decodeIfPresent(Int.self, forKey: .kind)) ?? 13
        range = try c.decode(Range.self, forKey: .range)
        selectionRange = try c.decode(Range.self, forKey: .selectionRange)
        children = (try? c.decodeIfPresent([CodeOutlineSymbol].self, forKey: .children)) ?? []
    }

    /// The symbol and its children, depth first, with their depth (the outline's rows).
    static func flatten(_ symbols: [CodeOutlineSymbol], depth: Int = 0) -> [(symbol: CodeOutlineSymbol, depth: Int)] {
        symbols.flatMap { [($0, depth)] + flatten($0.children, depth: depth + 1) }
    }
}

/// Why a start (or its plan, or a sync and restart) was refused, by the engine's stable code (never its message).
/// The host's own reasons (`machineChanged`) are cases too. Shown through `CodeServerMessages`.
enum CodeServerRefusal: Equatable, Sendable {
    /// No usable server program on the machine.
    case noServer
    /// The machine's login `PATH` has an entry that would find programs in the project (`pathEntry`), or the mirror's
    /// path can't be named (`nil`).
    case badPath(String?)
    case hostKeyUnknown(GitHostKeyQuestion?)
    case hostKeyChanged(GitHostKeyQuestion?)
    /// Another start of the project is under way (nothing ran).
    case starting
    /// A sync of the project to that machine is under way.
    case busy
    case limit
    case notConfigured
    case network
    case auth
    case notMirror
    case conflict([String])
    /// The machine refused the command.
    case invalid
    /// The build machine was edited or removed since the card was made.
    case machineChanged
    case other

    init(_ error: CodeNative.BridgeError) {
        switch error.code {
        case "noServer": self = .noServer
        case "badPath": self = .badPath(error.pathEntry)
        case "hostKeyUnknown": self = .hostKeyUnknown(GitHostKeyQuestion(code: error.code, detail: error.detail))
        case "hostKeyChanged": self = .hostKeyChanged(GitHostKeyQuestion(code: error.code, detail: error.detail))
        case "starting": self = .starting
        case "busy": self = .busy
        case "limit": self = .limit
        case "notConfigured": self = .notConfigured
        case "network": self = .network
        case "auth": self = .auth
        case "notMirror": self = .notMirror
        case "conflict": self = .conflict(error.detail?.paths ?? [])
        case "invalid": self = .invalid
        default: self = error.status == CodeNative.Status.limit ? .limit : .other
        }
    }

    /// The refusal's code, as tests and the start card's state name it.
    var code: String {
        switch self {
        case .noServer: "noServer"
        case .badPath: "badPath"
        case .hostKeyUnknown: "hostKeyUnknown"
        case .hostKeyChanged: "hostKeyChanged"
        case .starting: "starting"
        case .busy: "busy"
        case .limit: "limit"
        case .notConfigured: "notConfigured"
        case .network: "network"
        case .auth: "auth"
        case .notMirror: "notMirror"
        case .conflict: "conflict"
        case .invalid: "invalid"
        case .machineChanged: "machineChanged"
        case .other: "other"
        }
    }
}

extension CodeNative.BridgeError {
    /// `badPath`'s `detail.pathEntry` ("empty", "relative", "project", "unreadable"), read apart from the shared detail.
    var pathEntry: String? { detail?.pathEntry }
}
