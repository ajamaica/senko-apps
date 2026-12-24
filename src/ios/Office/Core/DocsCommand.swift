import Foundation

/// A document open in a Senko editor (SPEC.md "Agent tool and Draft with Senko" F).
@MainActor
protocol DocsOpenDocument: AnyObject {
    /// SPEC F.2: commits a pending IME composition and closes find, so an edit is computed on what
    /// the user sees. Called before an edit.
    func prepareForAgent()
    /// The editor's own WordCraft session for this document (nil only while it is still opening): the
    /// agent's reads, edits and exports run on what the editor shows, and an edit is one "Senko Edit"
    /// undo step there.
    var coreSession: (any DocsCoreSession)? { get }
}

enum DocsShowResult {
    case shown, alreadyOpen, busy
    /// Another screen covers the app and the editor can't show over it (B.8): `busy` with `coveredMessage`.
    case covered
}

/// A document open in the Rust core (`wd_call` 17-26, src/shared/core/include/senko_docs.h). A
/// protocol, so this folder still builds without senko-core (scripts/office/test-ios-core.sh); the
/// app's implementation is `DocsEngineCore` (Office/Docs). Every write runs at the session's current
/// revision. Errors are `DocsCoreError`.
protocol DocsCoreSession: Sendable {
    /// WD_READ_BLOCKS: `{"format","content","ids","next"?}` as JSON.
    func readBlocks(format: String, blocks: [String]?, from: String?) async throws -> Data
    /// WD_OUTLINE: `{"blocks","plainText"}` as JSON.
    func outline() async throws -> Data
    /// WD_PREPARE_AGENT_EDIT: the summary JSON (`{"revision","blocks","plainText","changed"}`)
    /// and the .docx to persist before `commitEdit`.
    func prepareAgentEdit(ops: Data) async throws -> (summary: Data, docx: Data)
    func commitEdit() async throws
    func cancelEdit() async
    /// The agent's edit as one step: prepare, `write` the prepared .docx, then commit (cancel when the
    /// write throws) -> the summary JSON. The editor's session runs the three with nothing in between
    /// (review I-2: no keystroke lost, no autosave racing the write).
    func applyAgentEdit(ops: Data, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data
    /// `append`: `markdown` after the last block, as one `applyAgentEdit` (the editor's session reads the last
    /// block in the same step, so typing there meanwhile can't make it stale).
    func appendAgentMarkdown(_ markdown: String, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data
    /// WD_MARKDOWN.
    func markdown() async throws -> String
    /// WD_SET_MARKDOWN: the body becomes the imported Markdown.
    func setMarkdown(_ markdown: String) async throws
    /// WD_SAVE_AS "docx".
    func docx() async throws -> Data
    /// WD_SAVE_AS "pdf".
    func pdf() async throws -> Data
    func close() async
}

/// The prepared `.docx` couldn't be written to the document's file.
struct DocsAgentWriteError: Error {}

extension DocsCoreSession {
    func applyAgentEdit(ops: Data, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        let prepared = try await prepareAgentEdit(ops: ops)
        do {
            try write(prepared.docx)
        } catch {
            await cancelEdit()
            throw DocsAgentWriteError()
        }
        try await commitEdit()
        return prepared.summary
    }

    func appendAgentMarkdown(_ markdown: String, write: @escaping @Sendable (Data) throws -> Void) async throws -> Data {
        let read = try JSONSerialization.jsonObject(with: try await readBlocks(format: "markdown", blocks: nil, from: nil)) as? [String: Any]
        let last = (read?["ids"] as? [String])?.last ?? "start"
        let ops = try JSONSerialization.data(withJSONObject: [["op": "insert_after", "id": last, "markdown": markdown]])
        return try await applyAgentEdit(ops: ops, write: write)
    }

}

/// A refusal from the Rust core: its `{code, message}` (and `ids` for `stale_ids`).
struct DocsCoreError: Error, Equatable {
    var code: String
    var message: String
    var ids: [String] = []
}

/// Opens file bytes (named for their format) in the Rust core.
typealias DocsOpenCore = @Sendable (_ name: String, _ file: Data) async throws -> any DocsCoreSession

/// What `senko-docs` needs from the app; tests pass fakes.
struct DocsEnvironment {
    /// The host folder that is `/var/senko/shared/Documents` to the agent.
    var documentsDir: URL
    /// A template's bytes by name (`OfficeEnvironment.template`).
    var template: (String) throws -> Data
    /// A guest path's UTF-8 text, at most 1 MiB; nil when it can't be read.
    var readInput: (String) -> String?
    /// A guest path's binary bytes, at most 20 MiB (for `insert_image` `"path"`); nil when unreadable.
    var readBinary: (String) -> Data? = { _ in nil }
    /// An `--out` guest path's host URL; nil when it doesn't resolve.
    var resolveOutput: (String) -> URL?
    /// The editor showing this document, if any (`OfficeOpenDocuments`).
    var openDocument: @MainActor (URL) -> DocsOpenDocument?
    var showInEditor: @MainActor (URL) -> DocsShowResult
    /// Whether an `--out` guest path is in a folder the user locked (a read-only mount).
    var isLocked: (String) -> Bool = { _ in false }
    /// The Rust core: `create`, and `read`, `outline`, `edit`, `append` and `export` on a document no
    /// editor has open, run on WordCraft's model here; a document open in the editor goes through the
    /// editor's own session.
    var openCore: DocsOpenCore
}

/// The `senko-docs` agent command (SPEC.md "Agent tool and Draft with Senko" B). The platform
/// checks the "Documents" permission for writes (`isWrite`) before calling `run`, and wraps
/// `Output` in its JSON envelope. Android mirror: office/core/DocsCommand.kt.
enum DocsCommand {
    static let tool = "senko-docs"
    static let guestFolder = "/var/senko/shared/Documents/"
    static let linkFolder = "senko://shared/Documents/"
    static let workspace = "/var/senko/workspace/"
    static let commands = ["list", "create", "read", "outline", "edit", "append", "export", "open"]
    static let writes: Set<String> = ["create", "edit", "append", "export"]
    static let templates = ["blank", "letter", "resume", "report"]
    static let busyMessage = "Another document is open in the editor. Ask the user to close it first."
    static let coveredMessage = "Another screen is open in Senko, so the editor can't show. Ask the user to close it first."

    struct Output {
        var exit: Int32
        var action: String
        var data: [String: Any]?
        var code: String?
        var message: String?
    }

    static let help = """
        senko-docs - Create, read and edit Word documents in /var/senko/shared/Documents

        USAGE:
          senko-docs list
          senko-docs create  <path> [--template blank|letter|resume|report] [--from-markdown <file>]
          senko-docs read    <path> [--format markdown|json] [--blocks <id,…>] [--from <id>]
          senko-docs outline <path>
          senko-docs edit    <path> --ops <file>
          senko-docs append  <path> --markdown <file>
          senko-docs export  <path> --to pdf|md [--out <path>]
          senko-docs open    <path>
          common: --help, -h, --compact, -q/--quiet

        <path> is NAME, NAME.docx, /var/senko/shared/Documents/NAME.docx or
        senko://shared/Documents/NAME.docx: only documents directly in that folder.
        <file> is a guest path to a UTF-8 file of at most 1 MiB (write it first; no stdin).
        create never overwrites: it takes the first free name ("NAME 2.docx") and prints it.
        read shows whole blocks up to 12,000 characters; when it stops early, next names the
        first block left out: continue with --from <next>.

        EXAMPLES:
          senko-docs list
          senko-docs create "Q3 Report" --template report --from-markdown /var/senko/workspace/q3.md
          senko-docs read "Q3 Report"
          senko-docs outline "Q3 Report"
          senko-docs edit "Q3 Report" --ops /var/senko/workspace/ops.json
          senko-docs append "Q3 Report" --markdown /var/senko/workspace/more.md
          senko-docs export "Q3 Report" --to pdf --out /var/senko/workspace/Q3.pdf
          senko-docs open "Q3 Report"

        EDIT OPS (ops.json is {"ops":[...]} or an array, 1 to 200 ops, applied all or nothing):
          {"op":"insert_after","id":"2-1a2b3c","markdown":"New paragraph"}   (id "start" = at the top)
          {"op":"replace","id":"3-4d5e6f","markdown":"## New heading"}
          {"op":"delete","id":"4-7a8b9c"}
          {"op":"set_style","id":"5-0d1e2f","style":"Heading2"}            (null removes the style)
          {"op":"set_run_props","id":"6-3a4b5c","props":{"bold":true,"color":"C00000","size":24}}   (size in half-points: 24 is 12 pt)
          {"op":"set_para_props","id":"6-3a4b5c","props":{"align":"center","space_before":12,"space_after":6,"line_spacing":1.15,"indent_left":36,"shading":"F5F5F5","border_bottom":"CBD5E1","border_left":"0F4761","keep_next":true}}
          {"op":"set_list","id":"6-3a4b5c","kind":"bullet|number|none","level":0,"restart":false}
          {"op":"set_table_props","id":"7-8a9b0c","props":{"columns":[180,288],"header_row":true,"header_shading":"1B365D","stripe_shading":"F8FAFC","borders":"all|horizontal|none"}}
          {"op":"insert_image","id":"7-8a9b0c","path":"/var/senko/attachments/chart.png","width":360,"alt":"Chart","align":"center"}
        Ids come from read or outline. They are positional: after any change, read again.
        Markdown: # ## ### headings, **bold**, *italic*, ~~strike~~, `code`, - / * / 1. lists
        (nested by indent, 2 or 4 spaces), - [ ] / - [x] checklists, | tables | with alignment,
        --- is a page break (use set_para_props border_bottom for a horizontal rule).
        #### and deeper headings become ###, a table takes at most 10 columns, ![alt](url)
        inserts no picture.
        [[preserved: …]] marks content you can't replace or delete.

        OUTPUT: create, edit and append print a card field: paste it into your reply, as is,
        to show the document card. link opens the document in Senko.
        """

    // MARK: - Arguments

    private static let globalFlags: Set<String> = ["--compact", "-q", "--quiet"]
    private static let flags: [String: Set<String>] = [
        "list": [],
        "create": ["--template", "--from-markdown"], "read": ["--format", "--blocks", "--from"], "outline": [],
        "edit": ["--ops"], "append": ["--markdown"], "export": ["--to", "--out"], "open": [],
    ]
    private static let inputFlags: Set<String> = ["--ops", "--markdown", "--from-markdown"]

    /// The arguments before `--`, which ends the options (B.13).
    private static func options(_ args: [String]) -> ArraySlice<String> { args.prefix { $0 != "--" } }

    private static func isHelp(_ args: [String]) -> Bool { options(args).contains("--help") || options(args).contains("-h") }

    /// The arguments without the platform's output flags (those after `--` are kept).
    private static func meaningful(_ args: [String]) -> [String] {
        let head = options(args)
        return head.filter { !globalFlags.contains($0) } + args[head.endIndex...]
    }

    /// `create`, `edit`, `append` and `export` need the "Documents" permission (B.11).
    static func isWrite(_ args: [String]) -> Bool {
        guard !isHelp(args), let command = meaningful(args).first else { return false }
        return writes.contains(command)
    }

    private struct Failure: Error {
        var code: String
        var message: String
        var exit: Int32 {
            switch code {
            case "invalid_args", "outside_documents", "invalid_ops": 2
            default: 1
            }
        }
    }

    private static func invalidArgs(_ message: String) -> Failure { Failure(code: "invalid_args", message: message) }

    private struct Parsed {
        var command: String
        var path: String
        var options: [String: String]
    }

    private static func parse(_ args: [String]) throws -> Parsed {
        var rest = meaningful(args)
        let command = rest.removeFirst()
        guard let allowed = flags[command] else {
            throw invalidArgs("Unknown command '\(command)'. Valid commands: \(commands.joined(separator: ", ")). Use --help for details.")
        }
        var positionals: [String] = []
        var options: [String: String] = [:]
        var i = 0
        var endOfOptions = false
        while i < rest.count {
            let arg = rest[i]
            i += 1
            if arg == "--", !endOfOptions {
                endOfOptions = true
                continue
            }
            guard !endOfOptions, arg.hasPrefix("-"), arg != "-" else {
                positionals.append(arg)
                continue
            }
            var name = arg
            var value: String?
            if let equals = arg.firstIndex(of: "=") {
                name = String(arg[..<equals])
                value = String(arg[arg.index(after: equals)...])
            }
            guard allowed.contains(name) else { throw invalidArgs("Unknown option '\(name)' for \(command). Use --help for details.") }
            if value == nil {
                guard i < rest.count else { throw invalidArgs("\(name) needs a value.") }
                value = rest[i]
                i += 1
            }
            guard options[name] == nil else { throw invalidArgs("\(name) is given more than once.") }
            options[name] = value
        }
        if command == "list" {
            guard positionals.isEmpty else { throw invalidArgs("Unexpected argument '\(positionals[0])'. Use --help for details.") }
            return Parsed(command: command, path: "", options: options)
        }
        guard let path = positionals.first else { throw invalidArgs("\(command) needs a document path. Use --help for details.") }
        guard positionals.count == 1 else { throw invalidArgs("Unexpected argument '\(positionals[1])'. Use --help for details.") }

        for name in inputFlags.sorted() where options[name] == "-" {
            throw invalidArgs("\(name) takes a guest file path; stdin (-) is not accepted. Write the text to a file first.")
        }
        if let template = options["--template"], !templates.contains(template) {
            throw invalidArgs("--template must be blank, letter, resume or report.")
        }
        if let format = options["--format"], format != "markdown", format != "json" {
            throw invalidArgs("--format must be markdown or json.")
        }
        switch command {
        case "edit" where options["--ops"] == nil: throw invalidArgs("edit needs --ops <file>.")
        case "append" where options["--markdown"] == nil: throw invalidArgs("append needs --markdown <file>.")
        case "export" where options["--to"] == nil: throw invalidArgs("export needs --to pdf or --to md.")
        default: break
        }
        if let to = options["--to"], to != "pdf", to != "md" { throw invalidArgs("--to must be pdf or md.") }
        return Parsed(command: command, path: path, options: options)
    }

    // MARK: - Paths (B.1, B.9)

    /// The document's file name for a `<path>`, or nil when it isn't directly in the Documents folder.
    static func fileName(_ raw: String) -> String? {
        var name: String
        if raw.hasPrefix(guestFolder) {
            name = String(raw.dropFirst(guestFolder.count))
            guard DocsCard.hasDocxExtension(name) else { return nil }
        } else if raw.hasPrefix(linkFolder) {
            guard let decoded = percentDecoded(String(raw.dropFirst(linkFolder.count))), DocsCard.hasDocxExtension(decoded) else {
                return nil
            }
            name = decoded
        } else {
            name = raw
            if !DocsCard.hasDocxExtension(name) { name += ".docx" }
        }
        guard !name.unicodeScalars.contains(where: { $0 == "/" || $0 == "\0" }) else { return nil }
        let stem = DocsCard.stem(name)
        return stem.isEmpty || stem == "." || stem == ".." ? nil : name
    }

    /// How a `<path>` resolves in the Documents folder (B.1).
    enum Resolution: Equatable {
        /// Not a document directly in the folder (`outside_documents`).
        case outside
        /// The file on disk.
        case found(URL)
        /// No such document; `create` uses this URL's name.
        case missing(URL)
        /// No exact match and several matches ignoring case and normalization, as written on disk.
        case ambiguous([String])
    }

    /// An exact match (same code points) first, then the one entry whose NFC, lowercased name
    /// equals the request's; several such entries are ambiguous.
    static func matchName(_ name: String, in entries: [String]) -> (match: String?, ambiguous: [String]) {
        if let exact = entries.first(where: { Array($0.unicodeScalars) == Array(name.unicodeScalars) }) { return (exact, []) }
        let key = lookupKey(name)
        let loose = entries.filter { lookupKey($0) == key }.sorted { a, b in
            let (x, y) = (Array(DocsCard.precomposed(a).utf8), Array(DocsCard.precomposed(b).utf8))
            return x != y ? x.lexicographicallyPrecedes(y) : Array(a.utf8).lexicographicallyPrecedes(Array(b.utf8))
        }
        return loose.count == 1 ? (loose[0], []) : (nil, loose)
    }

    private static func lookupKey(_ name: String) -> [Unicode.Scalar] {
        Array(name.precomposedStringWithCanonicalMapping.lowercased().unicodeScalars)
    }

    static func resolve(_ raw: String, in dir: URL) -> Resolution {
        guard let name = fileName(raw) else { return .outside }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let (match, ambiguous) = matchName(name, in: entries)
        guard let match else { return ambiguous.isEmpty ? .missing(dir.appendingPathComponent(name)) : .ambiguous(ambiguous) }
        let url = dir.appendingPathComponent(match)
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        guard type == .typeSymbolicLink else { return .found(url) }
        // A symbolic link counts only when it resolves to a file directly in the folder.
        let target = url.resolvingSymlinksInPath()
        guard target.deletingLastPathComponent().path == dir.resolvingSymlinksInPath().path else { return .outside }
        return .found(dir.appendingPathComponent(target.lastPathComponent))
    }

    /// B.1: the URL of the document on disk (or, when there is none, where `create` would put the
    /// name), or nil (`outside_documents`).
    static func documentURL(_ raw: String, in dir: URL) -> URL? {
        switch resolve(raw, in: dir) {
        case .outside: nil
        case .found(let url), .missing(let url): url
        case .ambiguous: dir.appendingPathComponent(fileName(raw)!)
        }
    }

    /// `senko://shared/Documents/` + the percent-encoded file name.
    static func link(for url: URL) -> String {
        linkFolder + DocsCard.percentEncoded(name(url))
    }

    /// The file name as the agent sees it: NFC, because file URLs on Apple platforms hand
    /// back decomposed names and Android keeps names as written.
    static func name(_ url: URL) -> String { DocsCard.precomposed(url.lastPathComponent) }

    /// The `senko://` form of a guest path under `/var/senko/`, each segment percent-encoded.
    static func guestLink(_ path: String) -> String? {
        let root = "/var/senko/"
        guard path.hasPrefix(root) else { return nil }
        return "senko://" + path.dropFirst(root.count).split(separator: "/", omittingEmptySubsequences: false)
            .map { DocsCard.percentEncoded(String($0)) }.joined(separator: "/")
    }

    /// One pass of percent-decoding; nil for a bad escape or bytes that aren't UTF-8.
    static func percentDecoded(_ text: String) -> String? {
        var bytes: [UInt8] = []
        let utf8 = Array(text.utf8)
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): b - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): b - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): b - UInt8(ascii: "A") + 10
            default: nil
            }
        }
        while i < utf8.count {
            if utf8[i] == UInt8(ascii: "%") {
                guard i + 2 < utf8.count, let high = hex(utf8[i + 1]), let low = hex(utf8[i + 2]) else { return nil }
                bytes.append(high << 4 | low)
                i += 3
            } else {
                bytes.append(utf8[i])
                i += 1
            }
        }
        return String(validating: bytes, as: UTF8.self)
    }

    private static func guestPath(_ url: URL) -> String { guestFolder + name(url) }

    private static func title(_ url: URL) -> String { DocsCard.stem(name(url)) }

    // MARK: - Running

    @MainActor
    static func run(_ args: [String], env: DocsEnvironment) async -> Output {
        if isHelp(args) || meaningful(args).isEmpty {
            return Output(exit: 0, action: "help", data: nil, code: nil, message: help)
        }
        let action = meaningful(args)[0]
        do {
            let parsed = try parse(args)
            return Output(exit: 0, action: action, data: try await execute(parsed, env: env), code: nil, message: nil)
        } catch let failure as Failure {
            return Output(exit: failure.exit, action: action, data: nil, code: failure.code, message: failure.message)
        } catch {
            return Output(exit: 1, action: action, data: nil, code: "io_error", message: "Something went wrong.")
        }
    }

    @MainActor
    private static func execute(_ parsed: Parsed, env: DocsEnvironment) async throws -> [String: Any] {
        if parsed.command == "list" {
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: env.documentsDir.path)) ?? []
            let docs: [[String: Any]] = entries
                .filter { DocsCard.hasDocxExtension($0) }
                .compactMap { entry -> (name: String, url: URL)? in
                    let url = env.documentsDir.appendingPathComponent(entry)
                    let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
                    return isFile ? (DocsCard.precomposed(entry), url) : nil
                }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                .map { ["name": $0.name, "title": DocsCard.stem($0.name), "path": guestFolder + $0.name, "link": link(for: $0.url), "open": env.openDocument($0.url) != nil] }
            return ["documents": docs]
        }
        let url: URL
        switch resolve(parsed.path, in: env.documentsDir) {
        case .outside:
            throw Failure(code: "outside_documents", message: "'\(parsed.path)' is not a document directly in "
                          + "/var/senko/shared/Documents. senko-docs works only there: copy the file in first.")
        case .found(let found):
            url = found
        case .missing(let missing):
            url = missing
        case .ambiguous(let names):
            guard parsed.command == "create" else {
                throw Failure(code: "not_found", message: "'\(parsed.path)' matches several documents that differ only in "
                              + "case: \(names.map { DocsCard.precomposed($0) }.joined(separator: ", ")). Use the exact name.")
            }
            url = env.documentsDir.appendingPathComponent(fileName(parsed.path)!)
        }
        if parsed.command != "create" {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            guard isFile else {
                throw Failure(code: "not_found", message: "No document '\(name(url))' in /var/senko/shared/Documents.")
            }
        }
        var inputs: [String: String] = [:]
        for name in inputFlags.sorted() {
            guard let path = parsed.options[name] else { continue }
            guard let text = env.readInput(path) else {
                throw invalidArgs("Can't read \(path): it must be an existing UTF-8 file of at most 1 MiB.")
            }
            inputs[name] = text
        }

        switch parsed.command {
        case "create":
            return try await createOnCore(parsed, name: fileName(parsed.path)!, markdown: inputs["--from-markdown"], env: env,
                                          openCore: env.openCore)
        case "open": return try open(url, env: env)
        default: break
        }

        // A document open in the editor: the editor's own session (not closed here).
        if let core = env.openDocument(url)?.coreSession {
            return try await onCore(parsed, url: url, inputs: inputs, env: env, session: core)
        }
        return try await onCore(parsed, url: url, inputs: inputs, env: env, openCore: env.openCore)
    }

    // MARK: - On the Rust core

    /// The fields `create`, `edit` and `append` share, from the core's body size and plain text.
    private static func changed(_ url: URL, plainText: String, blocks: Int) -> [String: Any] {
        let path = guestPath(url)
        return ["path": path, "title": title(url), "link": link(for: url),
                "card": DocsCard.fence(path: path, title: title(url), plainText: plainText), "blocks": blocks]
    }

    private static func object(_ json: Data) throws -> [String: Any] {
        guard let object = try JSONSerialization.jsonObject(with: json) as? [String: Any] else {
            throw CocoaError(.coderReadCorrupt)
        }
        return object
    }

    /// The core's agent-edit refusals as the command's errors (B.12): `stale_ids` gets its ids after
    /// the message; anything else is the command's generic failure.
    @MainActor
    private static func onCore<T: Sendable>(_ work: @MainActor () async throws -> T) async throws -> T {
        do {
            return try await work()
        } catch let error as DocsCoreError {
            switch error.code {
            case "stale_ids": throw Failure(code: error.code, message: "\(error.message): \(error.ids.joined(separator: ", "))")
            // busy: Ask Senko holds the open document for another chat's message (DocsEditorHost); conflict: its file
            // changed outside Senko while Ask held it (final review I3, as Android).
            case "invalid_ops", "protected_block", "unknown_style", "busy", "conflict": throw Failure(code: error.code, message: error.message)
            default: throw error
            }
        }
    }

    /// The document on disk, opened in the core. A file the core refuses is `unsupported`.
    @MainActor
    private static func openOnCore(_ url: URL, _ openCore: DocsOpenCore) async throws -> any DocsCoreSession {
        let bytes: Data
        do { bytes = try Data(contentsOf: url) } catch {
            throw Failure(code: "io_error", message: "Couldn't read '\(name(url))'.")
        }
        do {
            return try await openCore("document.docx", bytes)
        } catch {
            throw Failure(code: "unsupported", message: "'\(name(url))' can't be opened: it isn't a Word (.docx) "
                          + "document, or it is encrypted.")
        }
    }

    /// `read`, `outline`, `edit`, `append` and `export` on a document no editor has open.
    @MainActor
    private static func onCore(_ parsed: Parsed, url: URL, inputs: [String: String], env: DocsEnvironment,
                               openCore: DocsOpenCore) async throws -> [String: Any] {
        let session = try await openOnCore(url, openCore)
        do {
            let data = try await onCore(parsed, url: url, inputs: inputs, env: env, session: session)
            await session.close()
            return data
        } catch {
            await session.close()
            throw error
        }
    }

    @MainActor
    private static func onCore(_ parsed: Parsed, url: URL, inputs: [String: String], env: DocsEnvironment,
                               session: any DocsCoreSession) async throws -> [String: Any] {
        switch parsed.command {
        case "read":
            let format = parsed.options["--format"] ?? "markdown"
            var blocks: [String]?
            if let list = parsed.options["--blocks"] {
                let wanted = list.split(separator: ",", omittingEmptySubsequences: false)
                    .map { DocsCard.trimmed(String($0)) }.filter { !$0.isEmpty }
                guard !wanted.isEmpty else { throw invalidArgs("--blocks needs block ids, separated by commas.") }
                blocks = wanted
            }
            var from: String?
            if let id = parsed.options["--from"] {
                let trimmed = DocsCard.trimmed(id)
                guard !trimmed.isEmpty else { throw invalidArgs("--from needs a block id.") }
                from = trimmed
            }
            let read = try object(try await onCore { try await session.readBlocks(format: format, blocks: blocks, from: from) })
            var out: [String: Any] = ["path": guestPath(url), "title": title(url), "format": format, "content": read["content"] ?? ""]
            if let next = read["next"] { out["next"] = next }
            return out
        case "outline":
            let outline = try object(try await onCore { try await session.outline() })
            return ["path": guestPath(url), "title": title(url), "blocks": outline["blocks"] ?? []]
        case "edit", "append":
            let summaryData: Data
            // Atomic, with the document's stable id put back on it (DocsDocumentID).
            let writeFile: @Sendable (Data) throws -> Void = { try OfficeDocumentID.docs.write($0, to: url) }
            do {
                if parsed.command == "edit" {
                    let ops = try resolveImagePaths(in: Data(inputs["--ops"]!.utf8), readBinary: env.readBinary)
                    summaryData = try await onCore { try await session.applyAgentEdit(ops: ops, write: writeFile) }
                } else {
                    let markdown = inputs["--markdown"]!
                    summaryData = try await onCore { try await session.appendAgentMarkdown(markdown, write: writeFile) }
                }
            } catch is DocsAgentWriteError {
                throw Failure(code: "io_error", message: "Couldn't write '\(name(url))'.")
            }
            let summary = try object(summaryData)
            return changed(url, plainText: summary["plainText"] as? String ?? "", blocks: summary["blocks"] as? Int ?? 0)
                + ["changed": summary["changed"] ?? []]
        default:
            return try await export(url, options: parsed.options, env: env) {
                if parsed.options["--to"] == "pdf" { return try await session.pdf() }
                let markdown = try await session.markdown()
                return Data(markdown.utf8)
            }
        }
    }

    /// Resolves any `insert_image` op carrying a sandbox `"path"` into base64 `"data"` before handing
    /// the ops JSON to the Rust core (which never reads host paths).
    private static func resolveImagePaths(in opsData: Data, readBinary: (String) -> Data?) throws -> Data {
        guard let parsed = try? JSONSerialization.jsonObject(with: opsData) else { return opsData }
        var list: [Any]
        var wrapped: [String: Any]?
        if let arr = parsed as? [Any] {
            list = arr
        } else if let obj = parsed as? [String: Any], let arr = obj["ops"] as? [Any] {
            list = arr
            wrapped = obj
        } else {
            return opsData
        }
        var changed = false
        for i in 0..<list.count {
            guard var op = list[i] as? [String: Any],
                  (op["op"] as? String) == "insert_image",
                  op["data"] == nil,
                  let path = op["path"] as? String, !path.isEmpty else { continue }
            guard let bytes = readBinary(path) else {
                throw invalidArgs("op \(i + 1): can't read image \(path): it must be an existing file of at most 20 MiB in the sandbox.")
            }
            op["data"] = bytes.base64EncodedString()
            op.removeValue(forKey: "path")
            list[i] = op
            changed = true
        }
        guard changed else { return opsData }
        let out: Any
        if var obj = wrapped {
            obj["ops"] = list
            out = obj
        } else {
            out = list
        }
        return try JSONSerialization.data(withJSONObject: out)
    }

    /// B.3 on the core: the template's body becomes the imported Markdown (one empty paragraph
    /// when it has no blocks; the section properties stay), built before anything is written.
    @MainActor
    private static func createOnCore(_ parsed: Parsed, name: String, markdown: String?, env: DocsEnvironment,
                                     openCore: DocsOpenCore) async throws -> [String: Any] {
        let templateName = parsed.options["--template"] ?? "blank"
        var bytes: Data
        do { bytes = try env.template(templateName) } catch {
            throw Failure(code: "io_error", message: "The \(templateName) template is missing.")
        }
        if let markdown {
            do {
                let session = try await openCore("\(templateName).docx", bytes)
                do {
                    try await session.setMarkdown(markdown)
                    bytes = try await session.docx()
                    await session.close()
                } catch {
                    await session.close()
                    throw error
                }
            } catch {
                throw Failure(code: "io_error", message: "Couldn't create '\(name)'.")
            }
        }
        let url: URL
        do { url = try DocumentStore(root: env.documentsDir).create(title: DocsCard.stem(name), template: bytes) } catch {
            throw Failure(code: "io_error", message: "Couldn't create '\(name)'.")
        }
        let session = try await openOnCore(url, openCore)
        let outline: [String: Any]
        do {
            outline = try object(try await session.outline())
            await session.close()
        } catch {
            await session.close()
            throw Failure(code: "io_error", message: "Couldn't read '\(Self.name(url))'.")
        }
        let plainText = outline["plainText"] as? String ?? ""
        return changed(url, plainText: plainText, blocks: (outline["blocks"] as? [Any])?.count ?? 0)
            + ["words": DocsCard.words(plainText: plainText)]
    }

    @MainActor
    private static func open(_ url: URL, env: DocsEnvironment) throws -> [String: Any] {
        switch env.showInEditor(url) {
        case .shown: return ["path": guestPath(url), "title": title(url), "opened": true]
        case .alreadyOpen: return ["path": guestPath(url), "title": title(url), "opened": true, "already_open": true]
        case .busy: throw Failure(code: "busy", message: busyMessage)
        case .covered: throw Failure(code: "busy", message: coveredMessage)
        }
    }

    /// B.7. `render` makes the file's bytes (Markdown or PDF) once `--out` passed its checks.
    @MainActor
    private static func export(_ url: URL, options: [String: String], env: DocsEnvironment,
                               render: @MainActor () async throws -> Data) async throws -> [String: Any] {
        let format = options["--to"]!
        let out = options["--out"] ?? "\(workspace)\(title(url)).\(format)"
        func intoDocuments() -> Failure {
            invalidArgs("Can't write to \(out): exports don't go in /var/senko/shared/Documents. "
                        + "Use a path such as \(workspace)\(title(url)).\(format).")
        }
        // `..` can't detour into Documents: the check is on the path with `.` and `..` collapsed.
        if (normalizedGuestPath(out) + "/").hasPrefix(guestFolder) { throw intoDocuments() }
        // A folder the user locked (a read-only mount) is never written, as file_write refuses it.
        if env.isLocked(normalizedGuestPath(out)) {
            throw invalidArgs("Can't write to \(out): that folder is locked (read-only). "
                              + "Use a path such as \(workspace)\(title(url)).\(format).")
        }
        /// The folder `out` resolves to, symlinks resolved, after the checks; nil when it fails one.
        func checkedFolder() -> URL? {
            guard let target = env.resolveOutput(out) else { return nil }
            let folder = target.deletingLastPathComponent().resolvingSymlinksInPath()
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return nil }
            return folder
        }
        guard let target = env.resolveOutput(out), let folder = checkedFolder() else {
            throw invalidArgs("Can't write to \(out): use a path in an existing folder, such as \(workspace)\(title(url)).\(format).")
        }
        // B.7: an export never lands in the Documents folder, so it can't replace a document.
        let documents = env.documentsDir.resolvingSymlinksInPath().path + "/"
        if (folder.path + "/").hasPrefix(documents) { throw intoDocuments() }
        do {
            let data = try await render()
            // Rendering can take a while: `out` is resolved again just before writing, and must still
            // be the same folder (a link swapped in meanwhile is refused). From here on only the
            // checked, symlink-free folder is used.
            guard let again = env.resolveOutput(out), again.path == target.path, checkedFolder()?.path == folder.path,
                  !env.isLocked(normalizedGuestPath(out)) else { throw CocoaError(.fileWriteNoPermission) }
            try place(data, named: target.lastPathComponent, in: folder,
                      replacingCaseVariants: options["--out"] == nil)
        } catch {
            throw Failure(code: "io_error", message: "Couldn't export '\(name(url))' to \(out).")
        }
        var data: [String: Any] = ["path": guestPath(url), "out": out]
        if let link = guestLink(out) { data["link"] = link }
        return data
    }
}

extension DocsCommand {
    /// The JSON text of `object` as senko-docs writes it (B.12): `/` is never escaped, so links and
    /// paths can be copied from the output as is; `"`, `\\` and control characters are. Pretty and
    /// with sorted keys unless `compact`. Pinned by agent/output-strings.json.
    static func json(_ object: Any, compact: Bool) -> String? {
        var options: JSONSerialization.WritingOptions = [.withoutEscapingSlashes, .fragmentsAllowed]
        if !compact { options.formUnion([.prettyPrinted, .sortedKeys]) }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An absolute guest path with `.` and `..` collapsed against `/`, never above it; empty
    /// segments dropped. A relative path is returned as is.
    static func normalizedGuestPath(_ path: String) -> String {
        guard path.hasPrefix("/") else { return path }
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return "/" + parts.joined(separator: "/")
    }

    /// Writes an export as `name` in `folder` (already resolved and checked): a temporary file in the
    /// folder, moved over the target, which is replaced only when it is a regular file (anything else
    /// there is left alone: io_error). The folder is checked again just before the move.
    ///
    /// The default export (`/var/senko/workspace/NAME.ext`, B.7) also replaces the earlier one when
    /// that one's name differs from NAME only in case or normalization (the document was renamed):
    /// `replacingCaseVariants` removes such a sibling, a regular file only. An explicit --out never
    /// removes another file.
    fileprivate static func place(_ data: Data, named name: String, in folder: URL, replacingCaseVariants: Bool) throws {
        let fm = FileManager.default
        let target = folder.appendingPathComponent(name)
        let temp = folder.appendingPathComponent(".senko-docs-\(UUID().uuidString).tmp")
        try data.write(to: temp, options: .withoutOverwriting)
        defer { try? fm.removeItem(at: temp) }
        func regularFile(_ url: URL) -> Bool {
            (try? fm.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType == .typeRegular
        }
        if replacingCaseVariants {
            let key = name.precomposedStringWithCanonicalMapping.lowercased()
            for sibling in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
            where Array(sibling.unicodeScalars) != Array(name.unicodeScalars)
                && sibling.precomposedStringWithCanonicalMapping.lowercased() == key {
                let url = folder.appendingPathComponent(sibling)
                if regularFile(url) { try fm.removeItem(at: url) }
            }
        }
        // The folder is still the checked one (no link swapped into its path since).
        guard folder.resolvingSymlinksInPath().path == folder.path,
              temp.deletingLastPathComponent().resolvingSymlinksInPath().path == folder.path
        else { throw CocoaError(.fileWriteNoPermission) }
        if (try? fm.attributesOfItem(atPath: target.path)) != nil {
            guard regularFile(target) else { throw CocoaError(.fileWriteFileExists) }
            _ = try fm.replaceItemAt(target, withItemAt: temp)
        } else {
            try fm.moveItem(at: temp, to: target)
        }
    }
}

private extension Dictionary where Key == String, Value == Any {
    static func + (lhs: Self, rhs: Self) -> Self { lhs.merging(rhs) { $1 } }
}
