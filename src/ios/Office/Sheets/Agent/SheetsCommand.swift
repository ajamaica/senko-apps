import Foundation
import SenkoSheets

/// A spreadsheet open in a Sheets screen, as `senko-sheets` reaches it (agent.md "Sessions and
/// revisions"): reads, edits, copies and exports go through the editor's session, on its lane, so
/// they see what the user sees and the editor shows what the agent did.
@MainActor
protocol SheetsOpenWorkbook: AnyObject {
    var workbookURL: URL { get }
    /// U-3 isn't answered: saving would remove something and the user hasn't chosen Keep Editing.
    var agentNeedsCopy: Bool { get }
    /// Runs `work` as one lane step, with the engine and the session's revision.
    func agentStep<T>(_ work: @escaping @MainActor (SheetsEngine, UInt64) async throws -> T) async throws -> T
    /// The agent's edit (spec ruling 13, agent.md "How an edit runs"), after the command checked
    /// `--revision` and `check_edit`: the user's draft committed, `--revision` again, prepare at the
    /// editor's revision, keep the file's bytes, `write` the new ones, commit; then the editor
    /// refreshes and shows its note. Throws `SheetsCommand.Failure`.
    func applyAgentEdit(_ commands: Data, expected: UInt64?, write: @escaping (Data) throws -> Void) async throws -> SheetsAgentEditResult
}

/// What an agent edit through an open editor did.
struct SheetsAgentEditResult {
    var before: UInt64
    var revision: UInt64
    /// `SS_COMMIT_EDIT`'s per-command results (capped by the engine).
    var results: Any?
}

/// What `senko-sheets` needs from the app; tests pass fakes.
struct SheetsCommandEnvironment {
    /// The host folder that is `/var/senko/shared/Documents` to the agent.
    var documentsDir: URL
    /// The Sheets editor showing this file, if any (`OfficeOpenDocuments`).
    var openWorkbook: @MainActor (URL) -> SheetsOpenWorkbook? = { _ in nil }
    /// A Sheets screen holds the file but has no workbook to share (it is opening or closing).
    var isClaimed: @MainActor (URL) -> Bool = { _ in false }
    /// That screen is closing (its last save is running): the command waits for it (R4f review M6).
    var isClosing: @MainActor (URL) -> Bool = { _ in false }
    /// How long a command waits for a closing screen before it refuses as `closed`.
    var closeWait: Duration = .seconds(30)
    /// `SS_AGENT`.
    var agent: SheetsAgentCall = SheetsAgentEngine.live
    /// Writes a file's new bytes in place, atomically, keeping its Ask Senko id (SheetsDocumentID).
    var write: @Sendable (Data, URL) throws -> Void = { data, url in try SheetsDocumentID.write(data, to: url) }
    /// A `--commands-file` guest path's UTF-8 text, at most 1 MiB; nil when it can't be read.
    var readInput: (String) -> String? = { _ in nil }
    /// What the guest piped in: read silently when no batch option is given (or `--commands -`).
    /// Not advertised (agent.md names only the two options).
    var stdin: String?
    /// The device's number and date conventions for headless sessions (`SS_SET_LOCALE`).
    var locale: Data = SheetsLocale.json()
    /// Ask Senko: only this file, and only `outline`, `read` and `edit`.
    var scope: URL?
    /// Opens a spreadsheet in the Sheets editor (`senko-sheets open`).
    var showInEditor: @MainActor (URL) -> DocsShowResult = { _ in .shown }
}

/// The `senko-sheets` agent command, exactly as src/shared/sheets/agent.md specifies it: outline,
/// read, edit, create and export spreadsheets in /var/senko/shared/Documents. The engine formats
/// the outline and the capped read, checks edit batches and summarizes changes (`SS_AGENT`); this
/// host parses arguments, enforces the folder and U-3, picks the session (an open editor's, or a
/// headless one) and persists the bytes. Android mirror: office/sheets/agent/SheetsAgentCommand.kt.
enum SheetsCommand {
    static let tool = "senko-sheets"
    static let guestFolder = DocsCommand.guestFolder
    static let linkFolder = DocsCommand.linkFolder
    static let commands = ["list", "outline", "read", "edit", "create", "export", "open"]
    static let writes: Set<String> = ["edit", "create", "export"]
    /// R5 parity ruling: `.tsv` opens too, with CSV's one-sheet rules (its save writes the active sheet).
    /// R5 wave 2: `.xls` and `.xlt` are read and exported, and edited only with `--copy` (agent.md
    /// "Excel 97-2003 files").
    static let extensions: Set<String> = ["xlsx", "xlsm", "csv", "tsv", "xls", "xlt"]
    static let exportFormats = ["xlsx", "csv", "pdf"]
    /// The largest batch, as JSON text.
    static let maxCommandBytes = 1 << 20

    // MARK: Host messages (agent.md "Host messages")

    /// U-3 for a file open in Sheets: the agent never prompts.
    static let u3Message = "This file has content saving would remove; the user must choose Keep Editing or Edit a Copy first."
    /// U-3 for a file that isn't open.
    static let u3HeadlessMessage = "This file has content saving would remove. Edit a copy with --copy, or ask the user to open it in "
        + "Sheets and choose Keep Editing."
    /// `SS_HANDLE`, and a Sheets screen that holds the file while it opens or closes.
    static let closedMessage = "The spreadsheet closed while Senko was using it. Try again."
    static let batchShape = "The batch must be a JSON array of {\"id\", \"params\"} commands."
    /// agent.md's denial text, word for word (both platforms; not the shared permission check's).
    static let denied = "Permission denied: the user didn't allow senko-sheets to change spreadsheets. Nothing was written. "
        + "To change permissions: [Open Permissions](senko://settings/permissions)"
    /// agent.md: `edit` of an `.xls` without `--copy` (`permission`, step 4 of "Order of checks").
    static let xlsMessage = "This is an Excel 97-2003 (.xls) workbook, which Senko can't save. Edit a copy with --copy (it is saved as .xlsx)."
    static let timedOut = "Permission denied: the request for 'senko-sheets' timed out. Nothing was written. "
        + "To change permissions: [Open Permissions](senko://settings/permissions)"

    static func staleMessage(_ given: UInt64, _ current: UInt64) -> String {
        "The spreadsheet changed (revision \(given) is now \(current)). Read it again and retry."
    }

    static func writeFailed(_ name: String) -> String { "Couldn't write '\(name)'. Nothing was changed." }
    static func commitRefused(_ name: String) -> String { "Couldn't keep the edit to '\(name)'. Nothing was changed." }
    /// A refused commit whose restore of the kept bytes failed too (final review M14).
    static func restoreFailed(_ name: String) -> String { "Couldn't keep the edit to '\(name)', and Senko couldn't restore '\(name)'." }

    /// The stable error codes (agent.md "Errors").
    enum Code: String {
        case notFound = "not_found", permission, stale, invalid, blocked, limit, engine
    }

    struct Failure: Error, Equatable {
        var code: Code
        var message: String

        init(code: Code, message: String) {
            self.code = code
            self.message = message
        }

        /// The engine's refusal: its code mapped, its message as it is; `SS_HANDLE` as `engine`
        /// with agent.md's text.
        init(_ error: SheetsEngine.BridgeError) {
            if error.status == UInt32(SS_HANDLE) {
                code = .engine
                message = SheetsCommand.closedMessage
                return
            }
            switch error.code {
            case "stale": code = .stale
            case "invalid": code = .invalid
            case "limit": code = .limit
            case "blocked": code = .blocked
            default: code = .engine
            }
            message = error.message
        }

        var exit: Int32 { code == .invalid ? 2 : 1 }
    }

    struct Output {
        var exit: Int32
        var action: String
        var data: [String: Any]?
        var code: String?
        var message: String?
    }

    /// agent.md's `--help` block, byte for byte (each line ends in a line feed). The tests compare it
    /// with the block extracted from agent.md.
    static let help = """
        senko-sheets - Read and edit spreadsheets in /var/senko/shared/Documents

        USAGE:
          senko-sheets list
          senko-sheets outline <file>
          senko-sheets read    <file> [--sheet NAME] [--range A1:H50] [--formulas]
          senko-sheets edit    <file> (--commands '<json>' | --commands-file <path>) [--revision N] [--copy]
          senko-sheets create  <file> [--sheet-name NAME] [--commands '<json>' | --commands-file <path>] [--replace]
          senko-sheets export  <file> --to xlsx|csv|pdf [--sheet NAME] [--out <file>]
          senko-sheets open    <file>
          common: --help, -h, --compact, -q/--quiet

        <file> is NAME, NAME.xlsx, /var/senko/shared/Documents/NAME.xlsx or
        senko://shared/Documents/NAME.xlsx (.xlsx, .xlsm, .xls, .csv or .tsv, directly in that folder).
        <path> is a guest path to a UTF-8 file of at most 1 MiB.
        read shows the display text of at most 2,000 cells or 32 KiB; read "next" for more.
        --revision N: the revision outline or read gave for a file open in Sheets; the edit
        is refused as stale if the file changed since. Files not open have no revision.
        --copy edits a copy (NAME copy) and leaves the file as it is. An .xls is edited
        only with --copy; its copy is .xlsx.

        EDIT COMMANDS: a JSON array of {"id": ..., "params": {...}}, 1 to 256, applied all or
        nothing as one undo step. Ranges are A1 ("B2", "A1:C9"); sheet is a name or 0-based index.
          cell.set {cell, input, sheet?}        input: "12.5", "=SUM(A1:A9)" or text
          edit.paste {at, text}                 text: rows split by newlines, cells by tabs
          edit.fillDown|fillRight {range}  edit.autoFill {source, target}  edit.fillSeries {range, step?}
          edit.clearContents|clearFormats|clearAll {range}
          home.insertRows|deleteRows {rows: "2:3"}  home.insertColumns|deleteColumns {cols: "B:C"}
          home.hideRows|unhideRows {rows: "2:3"}  home.hideColumns|unhideColumns {cols: "B:C"}
          home.insertSheet {name?}  sheet.rename {sheet, name}  home.deleteSheet {sheet}
          sheet.move {sheet, to, copy?}  sheet.hide|unhide|activate {sheet}  sheet.tabColor {sheet?, color}
          home.numberFormat {range, format: "Number", "Currency", "Percentage", "Short Date" or "Text"}
          home.numberFormat {range, code: "0.00"}  home.percent {range}
          home.bold|italic|underline|strikethrough {range, on?}  home.fontSize {range, size}
          home.fontName {range, name}  home.fontColor|fillColor {range, color: "#RRGGBB"}
          home.borders {range, preset: "all", "outside" or "none", style?}
          home.alignLeft|alignCenter|alignRight|alignTop|alignMiddle|alignBottom {range}
          home.increaseIndent|decreaseIndent {range}
          home.wrapText {range, on?}  home.mergeCenter|mergeCells|mergeAcross|unmergeCells {range}
          home.formatAsTable {range, name?, style?}  table.style {table, style}  table.totalRow {table, on?}
          home.conditionalFormat {range, type, operator?, value?, preset?}  home.clearRules {range?|sheet}
          insert.chart {range, type?, subtype?, title?, at?, width?, height?}
          chart.set {chart, type?, title?, legend?, dataLabels?}  chart.switchRowColumn|delete {chart}
          view.freezeTopRow|freezeFirstColumn|freezePanes|unfreezePanes {}
          data.sortAscending|sortDescending {range, column?}  data.sort {range, header?, keys}
          data.filter {range}  data.clearFilter {}  data.validation {range, type, ...}
          formulas.defineName {name, refersTo, scope?}  formulas.deleteName {name, scope?}
          review.newComment|newNote {cell, text, author?}  (replaces the cell's comment or note)
          insert.link {cell, target: "https://...", "mailto:..." or "Sheet2!A1", text?, remove?}
          home.rowHeight {rows, height}  home.columnWidth {cols, width}  (sizes in points times 4/3)
          home.autofitRowHeight {rows}  home.autofitColumnWidth {cols}
          selection.set {range}  cell.get {cell}  selection.stats {}  history.list {}
          data.validate {cell, input}  review.workbookStatistics {}
        Type numbers and dates as in en-US (1234.5, 3/15/2023). Copy, cut, undo and redo
        belong to the user and are refused.

        OUTPUT: edit, create and export print a card field: paste it into your reply, as is.

        """

    // MARK: - Arguments

    private static let globalFlags: Set<String> = ["--compact", "-q", "--quiet"]
    /// Options that take a value.
    private static let valued: [String: Set<String>] = [
        "list": [], "outline": [], "read": ["--sheet", "--range"], "edit": ["--commands", "--commands-file", "--revision"],
        "create": ["--sheet-name", "--commands", "--commands-file"], "export": ["--to", "--sheet", "--out"], "open": [],
    ]
    /// Options that are switches.
    private static let switches: [String: Set<String>] = [
        "list": [], "outline": [], "read": ["--formulas"], "edit": ["--copy"], "create": ["--replace"], "export": [], "open": [],
    ]

    private static func options(_ args: [String]) -> ArraySlice<String> { args.prefix { $0 != "--" } }

    static func isHelp(_ args: [String]) -> Bool {
        options(args).contains("--help") || options(args).contains("-h") || meaningful(args).isEmpty
    }

    private static func meaningful(_ args: [String]) -> [String] {
        let head = options(args)
        return head.filter { !globalFlags.contains($0) } + args[head.endIndex...]
    }

    /// `edit`, `create` and `export` need the Sheets permission; reads never ask.
    static func isWrite(_ args: [String]) -> Bool {
        guard !isHelp(args), let command = meaningful(args).first else { return false }
        return writes.contains(command)
    }

    struct Parsed: Equatable {
        var command: String
        var file: String
        var options: [String: String]
        var flags: Set<String>
    }

    static func invalid(_ message: String) -> Failure { Failure(code: .invalid, message: message) }

    static func parse(_ args: [String]) throws -> Parsed {
        var rest = meaningful(args)
        let command = rest.removeFirst()
        guard let allowed = valued[command], let toggles = switches[command] else {
            throw invalid("Unknown command '\(command)'. Valid commands: \(commands.joined(separator: ", ")). Use --help for details.")
        }
        var positionals: [String] = []
        var options: [String: String] = [:]
        var flags: Set<String> = []
        var i = 0
        var endOfOptions = false
        while i < rest.count {
            let arg = rest[i]
            i += 1
            if arg == "--", !endOfOptions {
                endOfOptions = true
                continue
            }
            // Only `--name` is an option (as on Android); `-x` is an argument like any other.
            guard !endOfOptions, arg.hasPrefix("--") else {
                positionals.append(arg)
                continue
            }
            var name = arg
            var value: String?
            if let equals = arg.firstIndex(of: "=") {
                name = String(arg[..<equals])
                value = String(arg[arg.index(after: equals)...])
            }
            if toggles.contains(name) {
                guard value == nil else { throw invalid("\(name) takes no value.") }
                guard !flags.contains(name) else { throw invalid("\(name) is given more than once.") }
                flags.insert(name)
                continue
            }
            guard allowed.contains(name) else { throw invalid("Unknown option '\(name)' for \(command). Use --help for details.") }
            if value == nil {
                guard i < rest.count else { throw invalid("\(name) needs a value.") }
                value = rest[i]
                i += 1
            }
            guard options[name] == nil else { throw invalid("\(name) is given more than once.") }
            options[name] = name == "--range" ? value?.trimmingCharacters(in: .whitespaces) : value
        }
        if command == "list" {
            guard positionals.isEmpty else { throw invalid("Unexpected argument '\(positionals[0])'. Use --help for details.") }
            return Parsed(command: command, file: "", options: options, flags: flags)
        }
        guard let file = positionals.first else { throw invalid("\(command) needs a spreadsheet path. Use --help for details.") }
        guard positionals.count == 1 else { throw invalid("Unexpected argument '\(positionals[1])'. Use --help for details.") }
        if options["--commands"] != nil, options["--commands-file"] != nil {
            throw invalid("Use --commands or --commands-file, not both.")
        }
        if let revision = options["--revision"], UInt64(revision) == nil { throw invalid("--revision must be a whole number.") }
        if command == "export" {
            guard let to = options["--to"], exportFormats.contains(to) else {
                throw invalid("export needs --to xlsx, --to csv or --to pdf.")
            }
            if options["--sheet"] != nil, to != "csv" { throw invalid("--sheet works only with --to csv.") }
            if let out = options["--out"], outName(out, format: to) == nil {
                let ext = (out as NSString).pathExtension
                if !ext.isEmpty, ext.lowercased() != to, fileNamePart(out) != nil {
                    throw invalid("--out must end in .\(to), or have no extension.")
                }
                throw invalid("'\(out)' is not a spreadsheet directly in /var/senko/shared/Documents.")
            }
        }
        return Parsed(command: command, file: file, options: options, flags: flags)
    }

    // MARK: - Paths

    /// The extension of `name` when it is a spreadsheet's (`xlsx`, `xlsm`, `csv`, `tsv`, `xls`, `xlt`, any case).
    static func spreadsheetExtension(_ name: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        return extensions.contains(ext) ? ext : nil
    }

    /// An Excel 97-2003 workbook or template (`.xls`, `.xlt`): read and exported, never written.
    static func isXls(_ url: URL) -> Bool { ["xls", "xlt"].contains(url.pathExtension.lowercased()) }

    /// The file name part of a `<file>` (a name, a Documents guest path or a `senko://` link): nil
    /// when it isn't directly in the Documents folder.
    static func fileNamePart(_ raw: String) -> String? {
        var name = raw
        if raw.hasPrefix(guestFolder) {
            name = String(raw.dropFirst(guestFolder.count))
        } else if raw.hasPrefix(linkFolder) {
            guard let decoded = DocsCommand.percentDecoded(String(raw.dropFirst(linkFolder.count))) else { return nil }
            name = decoded
        } else if raw.hasPrefix("/") || raw.contains("://") {
            return nil
        }
        guard !name.isEmpty, !name.hasPrefix("."), !name.unicodeScalars.contains(where: { $0 == "/" || $0 == "\0" }) else { return nil }
        let stem = (name as NSString).deletingPathExtension
        return stem.isEmpty || stem == "." || stem == ".." ? nil : name
    }

    /// The file name for a `<file>`: a name without an extension gets `.xlsx`. Nil outside the folder.
    static func fileName(_ raw: String) -> String? {
        guard let name = fileNamePart(raw) else { return nil }
        return (name as NSString).pathExtension.isEmpty ? name + ".xlsx" : name
    }

    enum Resolution: Equatable {
        case outside
        case found(URL)
        case missing(URL)
        case ambiguous([String])
    }

    /// As `senko-docs` (B.1): an exact name first, then the one entry equal after NFC and
    /// lowercasing; a symbolic link counts only when it points at a file in the folder.
    static func resolve(_ raw: String, in dir: URL) -> Resolution {
        guard let name = fileName(raw) else { return .outside }
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let (match, ambiguous) = DocsCommand.matchName(name, in: entries)
        guard let match else { return ambiguous.isEmpty ? .missing(dir.appendingPathComponent(name)) : .ambiguous(ambiguous) }
        let url = dir.appendingPathComponent(match)
        let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        guard type == .typeSymbolicLink else { return .found(url) }
        let target = url.resolvingSymlinksInPath()
        guard target.deletingLastPathComponent().path == dir.resolvingSymlinksInPath().path,
              spreadsheetExtension(target.lastPathComponent) != nil else { return .outside }
        return .found(dir.appendingPathComponent(target.lastPathComponent))
    }

    static func name(_ url: URL) -> String { DocsCard.precomposed(url.lastPathComponent) }
    static func guestPath(_ url: URL) -> String { guestFolder + name(url) }
    /// agent.md `link`: the name's UTF-8 bytes, unreserved ones as they are, the rest `%XX`.
    static func link(for url: URL) -> String { linkFolder + DocsCard.percentEncoded(name(url)) }
    static func title(_ url: URL) -> String { (name(url) as NSString).deletingPathExtension }

    /// The format a file saves as: its own (`.xlsm` keeps macros, `.csv` stays CSV).
    static func saveFormat(_ url: URL) -> String { SheetsDocumentModel.saveFormat(ofExtension: url.pathExtension) }

    /// An --out name directly in the folder, with `format`'s extension (added when it has none);
    /// nil when it is outside the folder or has another extension.
    static func outName(_ raw: String, format: String) -> String? {
        guard var name = fileNamePart(raw) else { return nil }
        let ext = (name as NSString).pathExtension
        if ext.isEmpty { name += "." + format } else if ext.lowercased() != format { return nil }
        return name
    }

    // MARK: - Running

    /// The checks before the permission prompt (agent.md "Order of checks": the arguments, then the
    /// path). Nil when the command may go on to ask.
    @MainActor
    static func preflight(_ args: [String], env: SheetsCommandEnvironment) -> Output? {
        guard !isHelp(args) else { return nil }
        let action = meaningful(args)[0]
        do {
            let parsed = try parse(args)
            if parsed.command == "list" {
                if let scope = env.scope {
                    throw Failure(code: .permission, message: "Here Senko can only outline, read and edit \(name(scope)).")
                }
                return nil
            }
            _ = try batch(parsed, env: env)
            _ = try target(parsed, env: env)
            return nil
        } catch let failure as Failure {
            return Output(exit: failure.exit, action: action, data: nil, code: failure.code.rawValue, message: failure.message)
        } catch {
            return Output(exit: 1, action: action, data: nil, code: Code.engine.rawValue, message: error.localizedDescription)
        }
    }

    @MainActor
    static func run(_ args: [String], env: SheetsCommandEnvironment) async -> Output {
        if isHelp(args) { return Output(exit: 0, action: "help", data: nil, code: nil, message: help) }
        let action = meaningful(args)[0]
        do {
            let parsed = try parse(args)
            return Output(exit: 0, action: action, data: try await execute(parsed, env: env), code: nil, message: nil)
        } catch let failure as Failure {
            return Output(exit: failure.exit, action: action, data: nil, code: failure.code.rawValue, message: failure.message)
        } catch let error as SheetsEngine.BridgeError {
            let failure = Failure(error)
            return Output(exit: failure.exit, action: action, data: nil, code: failure.code.rawValue, message: failure.message)
        } catch {
            return Output(exit: 1, action: action, data: nil, code: Code.engine.rawValue, message: error.localizedDescription)
        }
    }

    /// The file a command names, checked in the path step: outside the folder, another extension,
    /// several matches, or a missing file (except for `create`, whose name rules apply instead).
    @MainActor
    private static func target(_ parsed: Parsed, env: SheetsCommandEnvironment) throws -> URL {
        guard let part = fileNamePart(parsed.file) else {
            throw invalid("'\(parsed.file)' is not a spreadsheet directly in /var/senko/shared/Documents.")
        }
        let ext = (part as NSString).pathExtension.lowercased()
        if parsed.command == "create" {
            guard ext.isEmpty || ext == "xlsx" else { throw invalid("create makes .xlsx files; '\(part)' has another extension.") }
        } else if !ext.isEmpty, !extensions.contains(ext) {
            throw invalid("'\(part)' isn't a spreadsheet Senko opens (.xlsx, .xlsm, .xls, .csv or .tsv).")
        }
        let url: URL
        switch resolve(parsed.file, in: env.documentsDir) {
        case .outside:
            throw invalid("'\(parsed.file)' is not a spreadsheet directly in /var/senko/shared/Documents.")
        case .found(let found):
            url = found
        case .missing(let missing):
            url = missing
        case .ambiguous:
            guard parsed.command == "create" else {
                throw Failure(code: .notFound, message: "'\(fileName(parsed.file)!)' matches several spreadsheets that differ only "
                              + "in case or accents. Use the exact name.")
            }
            url = env.documentsDir.appendingPathComponent(fileName(parsed.file)!)
        }
        if let scope = env.scope {
            guard ["outline", "read", "edit"].contains(parsed.command), key(url) == key(scope) else {
                throw Failure(code: .permission, message: "Here Senko can only outline, read and edit \(name(scope)).")
            }
        }
        let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
        if parsed.command == "create" {
            if FileManager.default.fileExists(atPath: url.path), !parsed.flags.contains("--replace") {
                throw invalid("'\(name(url))' already exists. Pass --replace to overwrite it, or pick another name.")
            }
        } else if !isFile {
            throw Failure(code: .notFound, message: "No spreadsheet '\(name(url))' in /var/senko/shared/Documents.")
        }
        return url
    }

    @MainActor
    private static func execute(_ parsed: Parsed, env: SheetsCommandEnvironment) async throws -> [String: Any] {
        if parsed.command == "list" {
            if let scope = env.scope {
                throw Failure(code: .permission, message: "Here Senko can only outline, read and edit \(name(scope)).")
            }
            let entries = (try? FileManager.default.contentsOfDirectory(atPath: env.documentsDir.path)) ?? []
            let sheets: [[String: Any]] = entries
                .filter { spreadsheetExtension($0) != nil }
                .compactMap { entry -> (name: String, url: URL)? in
                    let url = env.documentsDir.appendingPathComponent(entry)
                    let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
                    return isFile ? (DocsCard.precomposed(entry), url) : nil
                }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                .map { ["name": $0.name, "title": title($0.url), "path": guestFolder + $0.name, "link": link(for: $0.url), "open": env.openWorkbook($0.url) != nil || env.isClaimed($0.url)] }
            return ["spreadsheets": sheets]
        }
        let batch = try batch(parsed, env: env)
        let url = try target(parsed, env: env)
        switch parsed.command {
        case "create": return try await create(parsed, url: url, batch: batch, env: env)
        case "outline", "read": return try await read(parsed, url: url, env: env)
        case "edit": return try await edit(parsed, url: url, batch: batch!, env: env)
        case "open":
            switch env.showInEditor(url) {
            case .shown: return ["path": guestPath(url), "title": title(url), "opened": true]
            case .alreadyOpen: return ["path": guestPath(url), "title": title(url), "opened": true, "already_open": true]
            case .busy: throw Failure(code: .engine, message: DocsCommand.busyMessage)
            case .covered: throw Failure(code: .engine, message: DocsCommand.coveredMessage)
            }
        default: return try await export(parsed, url: url, env: env)
        }
    }

    /// A file's identity: its standardized, symlink-resolved path, NFC and lowercased.
    static func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping.lowercased()
    }

    // MARK: Sessions

    /// A headless session of `data` (named `fileName`) with the device's locale; `work` runs, then it closes.
    @MainActor
    static func headless<T>(_ data: Data, named fileName: String, env: SheetsCommandEnvironment,
                            _ work: (SheetsEngine, UInt64) async throws -> T) async throws -> T {
        let engine: SheetsEngine
        do {
            engine = try await SheetsEngine(name: fileName, file: data)
        } catch let error as SheetsEngine.BridgeError {
            throw Failure(error)
        }
        do {
            try await engine.setLocale(env.locale)
            let revision = try await engine.commands().revision
            let result = try await work(engine, revision)
            try? await engine.close()
            return result
        } catch {
            try? await engine.close()
            throw error
        }
    }

    /// The file at `url`, headless.
    @MainActor
    static func headless<T>(_ url: URL, env: SheetsCommandEnvironment,
                            _ work: (SheetsEngine, UInt64) async throws -> T) async throws -> T {
        guard let data = await Task.detached(operation: { readNoFollow(url) }).value else {
            throw Failure(code: .notFound, message: "No spreadsheet '\(name(url))' in /var/senko/shared/Documents.")
        }
        return try await headless(data, named: url.lastPathComponent, env: env, work)
    }

    /// A regular file's bytes, opened with `O_NOFOLLOW` after the path check, so a symbolic link
    /// swapped in since can't redirect the read (final review M15). Nil when it can't be read.
    nonisolated static func readNoFollow(_ url: URL) -> Data? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = Darwin.read(fd, &chunk, chunk.count)
            guard count >= 0 else { return nil }
            if count == 0 { break }
            data.append(contentsOf: chunk[0..<count])
        }
        return data
    }

    /// The open editor for `url`. A screen that is closing is waited for (its last save), and the
    /// command then goes on headless, as Android's claim joins the save (R4f review M6); one that is
    /// opening, or a close that takes longer than `closeWait`, refuses as `closed`. The answer comes in
    /// the same main-actor step as the last check, so a headless claim taken right after it holds.
    @MainActor
    private static func openEditor(_ url: URL, env: SheetsCommandEnvironment) async throws -> SheetsOpenWorkbook? {
        switch try await screen(url, env: env) {
        case .open(let open): return open
        case .none: return nil
        case .opening: throw Failure(code: .engine, message: closedMessage)
        }
    }

    enum Screen {
        case none
        case open(SheetsOpenWorkbook)
        /// A screen holds the file but has no workbook yet (it is opening).
        case opening

        var isNone: Bool { if case .none = self { true } else { false } }
    }

    /// The Sheets screen holding `url`, once a closing one has finished: its last save is waited for,
    /// up to `closeWait` (30 s), and then the command refuses as `closed` (fix round 1, M5). Answered in
    /// the same main-actor step as its last check, so a claim taken right after it holds.
    @MainActor
    static func screen(_ url: URL, env: SheetsCommandEnvironment) async throws -> Screen {
        let deadline = ContinuousClock.now.advanced(by: env.closeWait)
        while true {
            if let open = env.openWorkbook(url) { return .open(open) }
            guard env.isClaimed(url) else { return .none }
            guard env.isClosing(url) else { return .opening }
            guard ContinuousClock.now < deadline else { throw Failure(code: .engine, message: closedMessage) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Whether the file's own save would remove something (U-3), from its open warnings.
    static func needsCopy(_ engine: SheetsEngine, _ url: URL) -> Bool {
        !SheetsDroppedList.build(warnings: engine.openSheetWarnings, fileExtension: url.pathExtension).isEmpty
    }

    // MARK: outline, read

    @MainActor
    private static func read(_ parsed: Parsed, url: URL, env: SheetsCommandEnvironment) async throws -> [String: Any] {
        var request: [String: Any] = ["op": parsed.command]
        if parsed.command == "read" {
            if let sheet = parsed.options["--sheet"] { request["sheet"] = sheet }
            if let range = parsed.options["--range"] { request["range"] = range }
            request["formulas"] = parsed.flags.contains("--formulas")
        }
        let call = env.agent
        var answer: [String: Any]
        if let open = try await openEditor(url, env: env) {
            request["open"] = true
            answer = try await open.agentStep { engine, _ in try await SheetsAgentEngine.call(call, engine, request) }
        } else {
            answer = try await headless(url, env: env) { engine, _ in try await SheetsAgentEngine.call(call, engine, request) }
        }
        // `path` (and `link` for outline), then the reply as it is.
        answer["path"] = guestPath(url)
        if parsed.command == "outline" { answer["link"] = link(for: url) }
        return answer
    }

    // MARK: The batch

    /// The batch text as given (`--commands`, `--commands-file`, or silently stdin), checked to be a
    /// JSON array of objects. It goes to the engine as it is, never re-serialized.
    @MainActor
    static func batch(_ parsed: Parsed, env: SheetsCommandEnvironment) throws -> String? {
        guard parsed.command == "edit" || parsed.command == "create" else { return nil }
        var text = parsed.options["--commands"]
        if let path = parsed.options["--commands-file"] {
            guard let file = env.readInput(path) else { throw invalid("Couldn't read '\(path)': give a UTF-8 file of at most 1 MiB.") }
            text = file
        }
        if text == nil || text == "-" { text = env.stdin.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } }
        guard let text else {
            if parsed.command == "edit" { throw invalid("edit needs --commands '<json>' or --commands-file <path>.") }
            return nil
        }
        guard text.utf8.count <= maxCommandBytes else { throw Failure(code: .limit, message: "The batch is larger than 1 MiB.") }
        guard let list = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [Any],
              list.allSatisfy({ $0 is [String: Any] }) else { throw invalid(batchShape) }
        return text
    }

    /// `sheet.rename` of the first sheet put before the batch (create's `--sheet-name`), spliced
    /// into the text so the rest stays as given.
    static func prepending(_ command: [String: Any], to batch: String?) -> String {
        let head = String(data: (try? JSONSerialization.data(withJSONObject: command, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(),
                          encoding: .utf8) ?? "{}"
        guard let batch, let open = batch.firstIndex(of: "[") else { return "[\(head)]" }
        let rest = batch[batch.index(after: open)...]
        let empty = rest.trimmingCharacters(in: .whitespacesAndNewlines) == "]"
        return "[" + head + (empty ? "" : ",") + rest
    }

    // MARK: edit

    @MainActor
    private static func edit(_ parsed: Parsed, url: URL, batch: String, env: SheetsCommandEnvironment) async throws -> [String: Any] {
        let expected = parsed.options["--revision"].flatMap { UInt64($0) }
        let call = env.agent
        let json = Data(batch.utf8)
        // Step 4 (with U-3): an .xls is never written, open in Sheets or not; only --copy edits one,
        // and its copy is an .xlsx (agent.md "Excel 97-2003 files"). Decided from the extension.
        if isXls(url), !parsed.flags.contains("--copy") { throw Failure(code: .permission, message: xlsMessage) }
        let open = try await openEditor(url, env: env)
        if parsed.flags.contains("--copy") {
            // Edit a Copy: the copy's bytes are the editor session's state (never touched) or the
            // file's, in the copy's format; the edit then runs headless on the copy. U-3 never refuses it.
            let (bytes, format): (Data, String)
            if let open {
                (bytes, format) = try await open.agentStep { engine, _ in
                    let format = SheetsDroppedList.copyFormat(fileExtension: url.pathExtension, warnings: engine.openSheetWarnings)
                    return (try await engine.save(as: format).bytes, format)
                }
            } else {
                (bytes, format) = try await headless(url, env: env) { engine, _ in
                    let format = SheetsDroppedList.copyFormat(fileExtension: url.pathExtension, warnings: engine.openSheetWarnings)
                    return (try await engine.save(as: format).bytes, format)
                }
            }
            let copyName = DocumentStore(root: env.documentsDir).uniqueURL(for: title(url) + " copy", extension: format).lastPathComponent
            var data = try await headless(bytes, named: copyName, env: env) { engine, revision in
                try await SheetsAgentEngine.checkEdit(call, engine, batch: batch)
                let output = try await engine.edit(json, revision: revision)
                let saved = try await engine.save(as: format)
                let copy: URL
                do {
                    copy = try DocumentStore(root: env.documentsDir).create(title: title(url) + " copy", template: saved.bytes, extension: format)
                } catch {
                    throw Failure(code: .engine, message: writeFailed(copyName))
                }
                return try await edited(copy, engine: engine, call: call, before: revision, revision: nil,
                                        results: (try? SheetsAgentEngine.object(output))?["results"])
            }
            data["copy"] = true
            return data
        }
        if let open {
            // agent.md "Order of checks": U-3, then --revision, then check_edit (one lane step, after
            // the user's queued changes), then the engine. A refused revision or batch never commits
            // the user's draft; applyAgentEdit checks --revision again once the draft is in.
            guard !open.agentNeedsCopy else { throw Failure(code: .permission, message: u3Message) }
            try await open.agentStep { engine, revision in
                if let expected, expected != revision { throw Failure(code: .stale, message: staleMessage(expected, revision)) }
                try await SheetsAgentEngine.checkEdit(call, engine, batch: batch)
            }
            let write = env.write
            let result = try await open.applyAgentEdit(json, expected: expected) { bytes in try write(bytes, url) }
            return try await open.agentStep { engine, _ in
                try await edited(url, engine: engine, call: call, before: result.before, revision: result.revision, results: result.results)
            }
        }
        // Not open: --revision is ignored, and no reply carries a revision. The edit holds the file
        // until its write is done, so a Sheets screen opening it now waits (agent.md "The file's
        // claim"); taken before any await, in the same step as the check that it isn't open.
        let claim = OfficeOpenDocuments.claimForAgent(url)
        defer { OfficeOpenDocuments.release(claim) }
        try await OfficeOpenDocuments.turn(claim)
        return try await headless(url, env: env) { engine, revision in
            if needsCopy(engine, url) { throw Failure(code: .permission, message: u3HeadlessMessage) }
            try await SheetsAgentEngine.checkEdit(call, engine, batch: batch)
            let output = try await engine.edit(json, revision: revision)
            let saved = try await engine.save(as: saveFormat(url))
            do { try env.write(saved.bytes, url) } catch { throw Failure(code: .engine, message: writeFailed(name(url))) }
            return try await edited(url, engine: engine, call: call, before: revision, revision: nil,
                                    results: (try? SheetsAgentEngine.object(output))?["results"])
        }
    }

    /// The answer after an edit: `path`, `open`, `revision` (open files only), `results`, `changes`,
    /// `summary`, `card` and `link`.
    @MainActor
    private static func edited(_ url: URL, engine: SheetsEngine, call: SheetsAgentCall, before: UInt64, revision: UInt64?,
                               results: Any?) async throws -> [String: Any] {
        let summary = await SheetsAgentEngine.summarize(call, engine, before: before)
        var data: [String: Any] = ["path": guestPath(url), "link": link(for: url), "open": revision != nil]
        if let revision { data["revision"] = revision }
        data["results"] = results ?? []
        data["changes"] = summary?["sheets"] ?? []
        data["summary"] = summary?["summary"] ?? NSNull()
        data["card"] = await SheetsCard.fence(for: url, engine: engine, summary: summary)
        return data
    }

    // MARK: create

    @MainActor
    private static func create(_ parsed: Parsed, url: URL, batch: String?, env: SheetsCommandEnvironment) async throws -> [String: Any] {
        let exists = FileManager.default.fileExists(atPath: url.path)
        // A closing screen's last save is waited for, as an edit waits (fix round 1, M5).
        if exists, !(try await screen(url, env: env)).isNone {
            throw Failure(code: .permission, message: "'\(name(url))' is open in Sheets. Ask the user to close it first.")
        }
        // --replace writes the file: it holds the file's claim as a headless edit does.
        let claim = exists ? OfficeOpenDocuments.claimForAgent(url) : nil
        defer { if let claim { OfficeOpenDocuments.release(claim) } }
        if let claim { try await OfficeOpenDocuments.turn(claim) }
        // --replace of a file whose save would remove content is refused like edit (U-3).
        if exists, try await headless(url, env: env, { engine, _ in needsCopy(engine, url) }) {
            throw Failure(code: .permission, message: u3HeadlessMessage)
        }
        var text = batch
        if let sheetName = parsed.options["--sheet-name"] {
            text = prepending(["id": "sheet.rename", "params": ["sheet": 0, "name": sheetName]], to: batch)
        }
        let call = env.agent
        let engine = try await SheetsEngine()
        do {
            try await engine.setLocale(env.locale)
            let revision = try await engine.commands().revision
            var results: Any = []
            var summary: [String: Any]?
            if let text {
                try await SheetsAgentEngine.checkEdit(call, engine, batch: text)
                let output = try await engine.edit(Data(text.utf8), revision: revision)
                results = (try? SheetsAgentEngine.object(output))?["results"] ?? []
                summary = await SheetsAgentEngine.summarize(call, engine, before: revision)
            }
            let saved = try await engine.save(as: "xlsx")
            do {
                if exists {
                    try env.write(saved.bytes, url)
                } else {
                    try FileManager.default.createDirectory(at: env.documentsDir, withIntermediateDirectories: true)
                    try placeNew(saved.bytes, at: url)
                }
            } catch {
                throw Failure(code: .engine, message: writeFailed(name(url)))
            }
            var data: [String: Any] = ["path": guestPath(url), "link": link(for: url), "results": results]
            data["changes"] = summary?["sheets"] ?? []
            data["summary"] = summary?["summary"] ?? (text == nil ? "Nothing changed." : NSNull())
            data["card"] = await SheetsCard.fence(for: url, engine: engine, summary: summary)
            try? await engine.close()
            return data
        } catch {
            try? await engine.close()
            throw error
        }
    }

    // MARK: export

    @MainActor
    private static func export(_ parsed: Parsed, url: URL, env: SheetsCommandEnvironment) async throws -> [String: Any] {
        let format = parsed.options["--to"]!
        let store = DocumentStore(root: env.documentsDir)
        let wanted = parsed.options["--out"].flatMap { outName($0, format: format) } ?? "\(title(url)).\(format)"
        // It never overwrites: a taken name gets the first free one.
        let out = store.uniqueURL(for: (wanted as NSString).deletingPathExtension, extension: format)
        let sheet = parsed.options["--sheet"]
        let call = env.agent

        /// Saves `format` (after `sheet.activate` for a CSV's --sheet) and reads the card's grid.
        func save(_ engine: SheetsEngine, _ revision: UInt64) async throws -> (SheetsEngine.Saved, [String: Any]?) {
            if let sheet {
                do {
                    _ = try await engine.run(SheetsDocumentModel.command("sheet.activate", ["sheet": sheet]), revision: revision)
                } catch let error as SheetsEngine.BridgeError {
                    throw Failure(error)
                }
            }
            let saved: SheetsEngine.Saved
            do {
                saved = try await engine.save(as: format)
            } catch let error as SheetsEngine.BridgeError {
                throw Failure(error)
            }
            let list = try? await engine.sheets()
            var read: [String: Any] = ["op": "read", "range": "A1:D5", "format": "grid"]
            read["sheet"] = format == "csv" ? (sheet.map { $0 as Any } ?? list.map { $0.active as Any } ?? 0) : 0
            var grid = try? await SheetsAgentEngine.call(call, engine, read)
            if let count = list?.sheets.count { grid?["sheetCount"] = count }
            return (saved, grid)
        }

        let saved: SheetsEngine.Saved
        let grid: [String: Any]?
        if let open = try await openEditor(url, env: env) {
            if sheet != nil {
                // The editor's active sheet never moves: a headless session of its current state.
                let bytes = try await open.agentStep { engine, _ in try await engine.save(as: "xlsx").bytes }
                (saved, grid) = try await headless(bytes, named: title(url) + ".xlsx", env: env, save)
            } else {
                (saved, grid) = try await open.agentStep { engine, revision in try await save(engine, revision) }
            }
        } else {
            (saved, grid) = try await headless(url, env: env, save)
        }
        do { try placeNew(saved.bytes, at: out) } catch { throw Failure(code: .engine, message: writeFailed(name(out))) }
        var data: [String: Any] = ["path": guestPath(url), "out": guestPath(out), "link": link(for: out), "format": format]
        data["warnings"] = exportWarnings(saved.sheetWarnings)
        if format != "pdf" {
            let sheets = format == "csv" ? 1 : grid?["sheetCount"] as? Int
            data["card"] = SheetsCard.fence(SheetsCard.card(out, sheets: sheets, read: grid))
        }
        return data
    }

    /// export's `warnings` (agent.md "export"): the save's `dropped` and `changed` warnings, never
    /// `kept`, once per code in the save's order, as `{code, summary}` (the message when the summary
    /// is missing or blank). Android: `SheetsAgent.exportWarnings`.
    static func exportWarnings(_ warnings: [SheetWarning]) -> [[String: String]] {
        var seen: Set<String> = []
        return warnings.compactMap { warning in
            guard warning.effect != .kept, seen.insert(warning.code).inserted else { return nil }
            let summary = warning.summary.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            return ["code": warning.code, "summary": summary ?? warning.message]
        }
    }

    /// Writes a new file atomically and never over another: a hidden temp file in the same folder,
    /// moved into place (the move fails if the name was taken meanwhile).
    static func placeNew(_ data: Data, at url: URL) throws {
        let temp = url.deletingLastPathComponent().appendingPathComponent(".senko-sheets-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temp) }
        try data.write(to: temp)
        try FileManager.default.moveItem(at: temp, to: url)
    }
}
