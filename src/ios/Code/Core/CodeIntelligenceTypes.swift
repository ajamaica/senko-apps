import Foundation

// The engine's answers for a running language server's completion, signature help, hover and diagnostics
// (senko_code.h, SE_LSP_REQUEST and SE_LSP_DIAGNOSTICS; task-4a5a-report.md "Shapes"), as the editor reads them. Only the
// named fields are read. Every text field holds the server's text: untrusted, shown plain where nothing acts
// (`CodeServerText`), never logged, and none of it reaches Senko except a diagnostic's message on the chip, fenced as
// data (`CodeContext`). Android twin: code/core/CodeIntelligenceTypes.kt.

/// A JSON value, as a result event carries it until its request reads its kind's fields.
enum CodeJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([CodeJSON])
    case object([String: CodeJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([CodeJSON].self) { self = .array(value) }
        else { self = .object(try c.decode([String: CodeJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let value): try c.encode(value)
        case .number(let value): try c.encode(value)
        case .string(let value): try c.encode(value)
        case .array(let value): try c.encode(value)
        case .object(let value): try c.encode(value)
        }
    }

    var isNull: Bool { self == .null }

    /// The value read as `T` (nil when it doesn't read: the answer is dropped, never half used).
    func decode<T: Decodable>(_ type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

/// `{"line","character"}` (UTF-16) and a range of them, as SE_LSP_WAIT results carry them.
typealias CodeLspPoint = CodeOutlineSymbol.Point
typealias CodeLspRange = CodeOutlineSymbol.Range

extension CodeOutlineSymbol.Point {
    init(_ pos: CodePos) { self.init(line: pos.line, character: pos.col) }
}

/// `{"range","newText"}`: an auto-import edit in the request's own file (clamped by the engine).
struct CodeLspEdit: Codable, Equatable, Sendable {
    let range: CodeLspRange
    let newText: String
}

/// What the editor asks a running server (SE_LSP_REQUEST's `kind`).
enum CodeLspKind: Equatable, Sendable {
    case completion
    /// An item's `resolve` handle (the engine keeps the item behind it).
    case completionResolve(String)
    case hover
    case signatureHelp
    // Phase 5 Tasks 7b–9b: navigation and the person's edits (each started by the person, never by Senko).
    case definition
    case references(includeDeclaration: Bool)
    case prepareRename
    case rename(newName: String)
    /// Code actions over the selection (`pos` its start, `end` its end); `only` keeps those kinds (none: all).
    case codeActions(end: CodePos, only: [String])
    /// An action's `action` handle (the engine keeps the action behind it).
    case codeActionResolve(String)
    /// The editor's own settings for the file.
    case format(tabSize: Int, insertSpaces: Bool)
    case organizeImports

    /// The request's `kind` value.
    var json: Any {
        func pos(_ p: CodePos) -> [String: Any] { ["line": NSNumber(value: p.line), "col": NSNumber(value: p.col)] }
        switch self {
        case .completion: return "completion"
        case .completionResolve(let handle): return ["completionResolve": ["handle": handle]]
        case .hover: return "hover"
        case .signatureHelp: return "signatureHelp"
        case .definition: return "definition"
        case .references(let includeDeclaration): return ["references": ["includeDeclaration": includeDeclaration]]
        case .prepareRename: return "prepareRename"
        case .rename(let newName): return ["rename": ["newName": newName]]
        case .codeActions(let end, let only): return ["codeActions": ["end": pos(end), "only": only]]
        case .codeActionResolve(let handle): return ["codeActionResolve": ["handle": handle]]
        case .format(let tabSize, let insertSpaces):
            return ["format": ["tabSize": NSNumber(value: tabSize), "insertSpaces": insertSpaces]]
        case .organizeImports: return "organizeImports"
        }
    }
}

/// What a request came to.
enum CodeLspAnswer: Equatable, Sendable {
    /// The server's answer for `revision` (`stale`: the buffer has moved past it; never applied at its old place).
    case result(CodeJSON, revision: UInt64, stale: Bool)
    /// The server failed, timed out, or the file closed; or the request was cancelled.
    case failed
    /// The engine refused the request (its code: "noServer", "badRequest" for an evicted handle, …).
    case refused(String)
    /// The revision asked for is not the buffer's any more (SE_STALE); `revision` is the buffer's now.
    case notCurrent(UInt64)
}

/// One completion item, as the engine shaped it: `insert` is plain text (a snippet already made plain, `select` the
/// UTF-16 range in it to select), `range` (on the caret's line, holding the caret) what it replaces, else the word at
/// the caret; `additional` the auto-import edits for the same file. The item's command and data stay in the engine
/// behind `resolve`: nothing here can run one.
struct CodeCompletionItem: Codable, Equatable, Sendable {
    var label: String
    var kind: Int?
    var detail: String?
    var documentation: String?
    var sortText: String?
    var filterText: String?
    var insert: String
    var snippet: Bool
    var select: [Int]?
    var range: CodeLspRange?
    var additional: [CodeLspEdit]
    var resolve: String?

    init(label: String, kind: Int? = nil, detail: String? = nil, documentation: String? = nil, sortText: String? = nil,
         filterText: String? = nil, insert: String? = nil, snippet: Bool = false, select: [Int]? = nil, range: CodeLspRange? = nil,
         additional: [CodeLspEdit] = [], resolve: String? = nil) {
        self.label = label
        self.kind = kind
        self.detail = detail
        self.documentation = documentation
        self.sortText = sortText
        self.filterText = filterText
        self.insert = insert ?? label
        self.snippet = snippet
        self.select = select
        self.range = range
        self.additional = additional
        self.resolve = resolve
    }

    private enum CodingKeys: String, CodingKey {
        case label, kind, detail, documentation, sortText, filterText, insert, snippet, select, range, additional, resolve
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        kind = try? c.decodeIfPresent(Int.self, forKey: .kind)
        detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        documentation = try? c.decodeIfPresent(String.self, forKey: .documentation)
        sortText = try? c.decodeIfPresent(String.self, forKey: .sortText)
        filterText = try? c.decodeIfPresent(String.self, forKey: .filterText)
        insert = (try? c.decodeIfPresent(String.self, forKey: .insert)) ?? label
        snippet = (try? c.decodeIfPresent(Bool.self, forKey: .snippet)) ?? false
        let pair = try? c.decodeIfPresent([Int].self, forKey: .select)
        select = pair?.count == 2 ? pair : nil
        range = try c.decodeIfPresent(CodeLspRange.self, forKey: .range)
        additional = try c.decodeIfPresent([CodeLspEdit].self, forKey: .additional) ?? []
        resolve = try? c.decodeIfPresent(String.self, forKey: .resolve)
    }
}

/// `{"incomplete","items"}`: a list cut by the engine (2,000 items, the answer cap, the snippet budget) says so.
struct CodeCompletionList: Decodable, Equatable, Sendable {
    let incomplete: Bool
    let items: [CodeCompletionItem]

    private enum CodingKeys: String, CodingKey { case incomplete, items }

    init(incomplete: Bool, items: [CodeCompletionItem]) {
        self.incomplete = incomplete
        self.items = items
    }

    /// Items that don't read are dropped; the rest of the list survives.
    init(from decoder: Decoder) throws {
        struct Lenient: Decodable {
            let item: CodeCompletionItem?
            init(from decoder: Decoder) throws { item = try? CodeCompletionItem(from: decoder) }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        incomplete = (try? c.decodeIfPresent(Bool.self, forKey: .incomplete)) ?? false
        items = try c.decode([Lenient].self, forKey: .items).compactMap(\.item)
    }
}

/// `null | {"parts","range"?}`: a server's hover as plain text parts and code parts (the engine never hands over Markdown
/// to trust: a fence, `**`, a link or `<img>` in a part is just its text).
struct CodeHover: Decodable, Equatable, Sendable {
    enum Part: Equatable, Sendable {
        case text(String)
        case code(String, language: String?)
    }

    let parts: [Part]
    let range: CodeLspRange?

    private enum CodingKeys: String, CodingKey { case parts, range }
    private struct RawPart: Decodable { let text: String?; let code: String?; let language: String? }

    init(parts: [Part], range: CodeLspRange? = nil) {
        self.parts = parts
        self.range = range
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        parts = try c.decode([RawPart].self, forKey: .parts).compactMap { raw in
            if let code = raw.code { return .code(code, language: raw.language) }
            return raw.text.map(Part.text)
        }
        range = try? c.decodeIfPresent(CodeLspRange.self, forKey: .range)
    }
}

/// `null | {"signatures","activeSignature"?,"activeParameter"?}`: plain text; a parameter's `start`/`end` are UTF-16
/// offsets in its signature's label (absent when the server's text isn't in it). An index outside its list is absent.
struct CodeSignatureHelp: Decodable, Equatable, Sendable {
    struct Parameter: Decodable, Equatable, Sendable {
        let label: String
        let start: Int?
        let end: Int?
    }

    struct Signature: Decodable, Equatable, Sendable {
        let label: String
        let documentation: String?
        let parameters: [Parameter]
        let activeParameter: Int?

        private enum CodingKeys: String, CodingKey { case label, documentation, parameters, activeParameter }

        init(label: String, documentation: String? = nil, parameters: [Parameter] = [], activeParameter: Int? = nil) {
            self.label = label
            self.documentation = documentation
            self.parameters = parameters
            self.activeParameter = activeParameter
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            label = try c.decode(String.self, forKey: .label)
            documentation = try? c.decodeIfPresent(String.self, forKey: .documentation)
            parameters = (try? c.decodeIfPresent([Parameter].self, forKey: .parameters)) ?? []
            activeParameter = try? c.decodeIfPresent(Int.self, forKey: .activeParameter)
        }
    }

    let signatures: [Signature]
    let activeSignature: Int?
    let activeParameter: Int?

    init(signatures: [Signature], activeSignature: Int? = nil, activeParameter: Int? = nil) {
        self.signatures = signatures
        self.activeSignature = activeSignature
        self.activeParameter = activeParameter
    }

    /// The signature to show and its bold parameter (the signature's own active parameter first, then the answer's; an
    /// index outside its list means none is bold).
    var shown: (signature: Signature, parameter: Parameter?)? {
        guard !signatures.isEmpty else { return nil }
        let index = activeSignature.flatMap { signatures.indices.contains($0) ? $0 : nil } ?? 0
        let signature = signatures[index]
        let active = signature.activeParameter ?? activeParameter ?? 0
        return (signature, signature.parameters.indices.contains(active) ? signature.parameters[active] : nil)
    }
}

/// One diagnostic as SE_LSP_DIAGNOSTICS reads it: positions moved with edits and clamped into the open file's text,
/// `stale` once an edit touched it since the server sent it. `message`, `source` and `code` are the server's text.
struct CodeDiagnostic: Decodable, Equatable, Sendable, Hashable {
    enum Severity: String, Decodable, Sendable, Comparable, CaseIterable {
        case error, warning, info, hint

        private var rank: Int {
            switch self {
            case .error: 0
            case .warning: 1
            case .info: 2
            case .hint: 3
            }
        }

        static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }
    }

    let path: String
    let start: CodePos
    let end: CodePos
    let severity: Severity
    let message: String
    let source: String?
    let code: String?
    let stale: Bool

    init(path: String, start: CodePos, end: CodePos, severity: Severity, message: String, source: String? = nil,
         code: String? = nil, stale: Bool = false) {
        self.path = path
        self.start = start
        self.end = end
        self.severity = severity
        self.message = message
        self.source = source
        self.code = code
        self.stale = stale
    }

    private enum CodingKeys: String, CodingKey { case path, start, end, severity, message, source, code, stale }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        start = try c.decode(CodePos.self, forKey: .start)
        end = try c.decode(CodePos.self, forKey: .end)
        severity = (try? c.decode(Severity.self, forKey: .severity)) ?? .hint
        message = try c.decode(String.self, forKey: .message)
        source = try? c.decodeIfPresent(String.self, forKey: .source)
        code = try? c.decodeIfPresent(String.self, forKey: .code)
        stale = (try? c.decodeIfPresent(Bool.self, forKey: .stale)) ?? false
    }
}

/// SE_LSP_DIAGNOSTICS' answer: worst first, at most 2,000 (1,000 per file).
struct CodeDiagnosticsAnswer: Decodable, Equatable, Sendable {
    let diagnostics: [CodeDiagnostic]
    let truncated: Bool

    private enum CodingKeys: String, CodingKey { case diagnostics, truncated }

    init(diagnostics: [CodeDiagnostic], truncated: Bool = false) {
        self.diagnostics = diagnostics
        self.truncated = truncated
    }

    /// A diagnostic that doesn't read is dropped; the rest survive.
    init(from decoder: Decoder) throws {
        struct Lenient: Decodable {
            let value: CodeDiagnostic?
            init(from decoder: Decoder) throws { value = try? CodeDiagnostic(from: decoder) }
        }
        let c = try decoder.container(keyedBy: CodingKeys.self)
        diagnostics = try c.decode([Lenient].self, forKey: .diagnostics).compactMap(\.value)
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
    }
}

/// A server's text as the editor shows it: cut to the engine's cap (a host-side bound too, never trusting the answer's
/// size), then every hidden, bidi or control character drawn as a visible escape (`CodeVisibleText.plain`, the exact-text
/// rule). Shown with `Text(verbatim:)` or `CodeExactText`: no Markdown, no link, no HTML, nothing acts. Never logged.
enum CodeServerText {
    /// The engine's caps: 1 KiB for completion and signature text, 4 KiB for a diagnostic, 64 KiB for a hover.
    static let itemBytes = 1_024
    static let diagnosticBytes = 4_096
    static let hoverBytes = 65_536
    static let cutMarker = "…"

    /// `text` cut at `bytes` UTF-8 bytes (on a character boundary, with a marker), hidden characters made visible as
    /// `CodeVisibleText` escapes them (bidi overrides, zero-width and control characters as `\u{…}`), except that line
    /// breaks stay plain breaks and tabs are spaces: this is reading text, not a command to compare glyph by glyph.
    static func shown(_ text: String, bytes: Int) -> String {
        let kept = prefix(text, bytes: bytes)
        let cut = kept.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\t", with: "    ")
        // The marker is Senko's, added after the escapes (it is a symbol, which would show as one).
        return CodeVisibleText.pieces(cut).map { piece -> String in
            // Runs of right-to-left letters are set apart by left-to-right marks, as on the approval cards, so they
            // can't reorder the punctuation and digits around them.
            guard piece.escape else { return CodeVisibleText.isolatingRightToLeft(piece.text) }
            // The command view's markers for a break and trailing spaces go (the text itself never holds one unescaped:
            // they are symbols, which escape as `\u{…}`); everything else stays escaped.
            return piece.text.replacingOccurrences(of: "↵", with: "").replacingOccurrences(of: "␠", with: " ")
        }.joined() + (kept.utf8.count < text.utf8.count ? cutMarker : "")
    }

    /// `text` cut at `bytes` UTF-8 bytes, on a character boundary, with `cutMarker` when it was longer.
    static func cut(_ text: String, bytes: Int) -> String {
        let kept = prefix(text, bytes: bytes)
        return kept.utf8.count < text.utf8.count ? kept + cutMarker : kept
    }

    /// The longest start of `text` within `bytes` UTF-8 bytes, on a character boundary.
    private static func prefix(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        var count = 0
        var out = ""
        for character in text {
            let size = character.utf8.count
            if count + size > bytes { break }
            count += size
            out.append(character)
        }
        return out
    }
}
