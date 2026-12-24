package com.usesenko.app.office.sheets.agent

import com.usesenko.app.office.core.DocsCard
import com.usesenko.app.office.core.DocsCommand
import com.usesenko.app.office.core.DocsFolder
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.PathFolder
import com.usesenko.app.office.sheets.SheetFiles
import com.usesenko.app.office.sheets.SheetsSaves
import com.usesenko.app.office.sheets.SheetsSession
import com.usesenko.app.office.sheets.ask.SheetsDocumentId
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.CancellationException
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/**
 * What `senko-sheets` needs from the app; tests pass fakes. The handler runs [SheetsAgentCommand.run] on the main
 * thread, so [openEditor] and the editors run there; engine calls run on the Sheets core thread.
 */
class SheetsAgentEnvironment(
    /** The host folder that is `/var/senko/shared/Documents` to the agent. */
    val documentsDir: File,
    /** The editor showing a file, if any (OfficeOpenDocuments.sheetEditor). */
    val openEditor: (File) -> SheetsAgentEditor?,
    /** Whether any Sheets screen shows a file (a read-only second window included). */
    val isOpen: (File) -> Boolean = { false },
    /** Opens file bytes as a headless session (`SS_OPEN`). */
    val openSession: suspend (String, ByteArray) -> SheetsSession,
    /** A blank workbook (`SS_CREATE`). */
    val createSession: suspend () -> SheetsSession,
    /** The device locale for headless sessions (`SS_SET_LOCALE`), as the editors set it. */
    val localeJson: () -> String = { "{}" },
    /** A guest path's UTF-8 text, at most 1 MiB (`--commands-file`); null when it can't be read. */
    val readInput: (String) -> String? = { null },
    /** Opens the Documents folder pinned for every later step (the device walks to it by descriptor). */
    val openDocuments: () -> DocsFolder? = {
        runCatching { documentsDir.mkdirs() }
        PathFolder.open(documentsDir)
    },
    /** Opens a spreadsheet in the Sheets editor (`senko-sheets open`). */
    val showInEditor: (File) -> DocsShowResult = { DocsShowResult.SHOWN },
)

/**
 * The `senko-sheets` agent command, as src/shared/sheets/agent.md specifies it: outline, read, edit, create and export
 * spreadsheets in /var/senko/shared/Documents. Checks run in agent.md's order: the arguments ([parse]), the path
 * ([precheck]), then the permission (the handler, between [precheck] and [run]), then U-3, then the engine. The engine
 * answers the outline, the capped read, the allowlist and the change summary (`SS_AGENT`); this side parses, keeps to
 * Documents, routes an edit to an open editor or a headless session, and writes the files. iOS mirror: SheetsCommand.swift.
 */
object SheetsAgentCommand {
    const val TOOL = SheetsAgent.TOOL
    const val GUEST_FOLDER = "/var/senko/shared/Documents/"
    const val LINK_FOLDER = "senko://shared/Documents/"
    val COMMANDS = listOf("list", "outline", "read", "edit", "create", "export", "open")
    private val WRITES = setOf("edit", "create", "export")
    private val GLOBAL_FLAGS = setOf("--compact", "-q", "--quiet")

    /** Each command's options with a value, and its switches. */
    private val VALUES = mapOf(
        "list" to emptySet(),
        "outline" to emptySet(),
        "read" to setOf("--sheet", "--range"),
        "edit" to setOf("--commands", "--commands-file", "--revision"),
        "create" to setOf("--sheet-name", "--commands", "--commands-file"),
        "export" to setOf("--to", "--sheet", "--out"),
        "open" to emptySet(),
    )
    private val SWITCHES = mapOf(
        "list" to emptySet(),
        "outline" to emptySet(),
        "read" to setOf("--formulas"),
        "edit" to setOf("--copy"),
        "create" to setOf("--replace"),
        "export" to emptySet(),
        "open" to emptySet(),
    )
    private val EXPORTS = listOf("xlsx", "csv", "pdf")

    /** `senko-sheets --help`, byte for byte agent.md's `text` block (SheetsAgentCommandTest compares them). */
    val HELP = """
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
""".removePrefix("\n").removeSuffix("\n")

    data class Output(val exit: Int, val action: String, val data: JSONObject?, val code: String?, val message: String?) {
        /** `{"ok":true,"tool","action","data","timestamp"}`, or `{"ok":false,"tool","action","error":{"code","message"},"timestamp"}`. */
        fun envelope(): JSONObject {
            val out = JSONObject().put("ok", data != null).put("tool", TOOL).put("action", action)
            if (data != null) out.put("data", data) else out.put("error", JSONObject().put("code", code).put("message", message))
            return out.put("timestamp", timestamp())
        }
    }

    /** The envelope's `timestamp`, ISO 8601 in the device's zone (as the other offload commands write it). */
    fun timestamp(): String = java.text.SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", java.util.Locale.US).format(java.util.Date())

    fun failure(action: String, failure: SheetsAgentFailure) =
        Output(if (failure.code == "invalid") 2 else 1, action, null, failure.code, failure.message)

    // Arguments

    private fun options(args: List<String>) = args.takeWhile { it != "--" }

    fun isHelp(args: List<String>) = options(args).let { "--help" in it || "-h" in it } || meaningful(args).isEmpty()

    /** The arguments without the platform's output flags (those after `--` are kept). */
    private fun meaningful(args: List<String>): List<String> {
        val head = options(args)
        return head.filter { it !in GLOBAL_FLAGS } + args.drop(head.size)
    }

    /** `edit`, `create` and `export` need the "Sheets" permission. */
    fun isWrite(args: List<String>): Boolean {
        if (isHelp(args)) return false
        return meaningful(args).firstOrNull() in WRITES
    }

    /** The guest paths a call reads (`--commands-file`), in both the `--x v` and `--x=v` forms. */
    fun inputPaths(args: List<String>): Set<String> {
        val options = options(args)
        val out = linkedSetOf<String>()
        for ((i, arg) in options.withIndex()) {
            if (arg == "--commands-file") options.getOrNull(i + 1)?.let(out::add)
            if (arg.startsWith("--commands-file=")) out += arg.removePrefix("--commands-file=")
        }
        return out
    }

    class Parsed(val command: String, val path: String, val values: Map<String, String>, val switches: Set<String>) {
        fun has(switch: String) = switch in switches
    }

    private fun invalid(message: String) = SheetsAgentFailure("invalid", message)

    fun parse(args: List<String>): Parsed {
        val rest = meaningful(args)
        val command = rest.first()
        val values = VALUES[command]
            ?: throw invalid("Unknown command '$command'. Valid commands: ${COMMANDS.joinToString(", ")}. Use --help for details.")
        val switches = SWITCHES.getValue(command)
        val positionals = mutableListOf<String>()
        val given = mutableMapOf<String, String>()
        val on = mutableSetOf<String>()
        var i = 1
        var endOfOptions = false
        while (i < rest.size) {
            val arg = rest[i]
            i++
            if (arg == "--" && !endOfOptions) {
                endOfOptions = true
                continue
            }
            if (endOfOptions || !arg.startsWith("--")) {
                positionals += arg
                continue
            }
            var name = arg
            var value: String? = null
            val equals = arg.indexOf('=')
            if (equals >= 0) {
                name = arg.substring(0, equals)
                value = arg.substring(equals + 1)
            }
            when (name) {
                in switches -> {
                    if (value != null) throw invalid("$name takes no value.")
                    if (!on.add(name)) throw invalid("$name is given more than once.")
                }
                in values -> {
                    if (value == null) {
                        if (i >= rest.size) throw invalid("$name needs a value.")
                        value = rest[i]
                        i++
                    }
                    if (name in given) throw invalid("$name is given more than once.")
                    given[name] = value
                }
                else -> throw invalid("Unknown option '$name' for $command. Use --help for details.")
            }
        }
        if (command == "list") {
            if (positionals.isNotEmpty()) throw invalid("Unexpected argument '${positionals[0]}'. Use --help for details.")
            return Parsed(command, "", given, on)
        }
        val path = positionals.firstOrNull() ?: throw invalid("$command needs a spreadsheet path. Use --help for details.")
        if (positionals.size > 1) throw invalid("Unexpected argument '${positionals[1]}'. Use --help for details.")
        if ("--commands" in given && "--commands-file" in given) throw invalid("Use --commands or --commands-file, not both.")
        when (command) {
            "edit" -> if ("--commands" !in given && "--commands-file" !in given) throw invalid("edit needs --commands '<json>' or --commands-file <path>.")
            "export" -> {
                val to = given["--to"]
                if (to == null || to !in EXPORTS) throw invalid("export needs --to xlsx, --to csv or --to pdf.")
                if ("--sheet" in given && to != "csv") throw invalid("--sheet works only with --to csv.")
            }
        }
        given["--revision"]?.let { if (it.toLongOrNull()?.takeIf { n -> n >= 0 } == null) throw invalid("--revision must be a whole number.") }
        return Parsed(command, path, given, on)
    }

    // Paths

    /** How a `<file>` names a spreadsheet in Documents. */
    sealed interface Name {
        data class Ok(val name: String) : Name
        /** Not a file directly in Documents. */
        data object Outside : Name
        /** A file there, but not one Sheets opens. */
        data class Unsupported(val name: String) : Name
    }

    /**
     * The file name for a `<file>` (agent.md): `NAME` (`.xlsx` added when it has no extension), `NAME.ext`, a guest path or a
     * `senko://` link directly in Documents.
     */
    fun name(raw: String): Name {
        val name: String = when {
            raw.startsWith(GUEST_FOLDER) -> raw.substring(GUEST_FOLDER.length)
            raw.startsWith(LINK_FOLDER) -> DocsCommand.percentDecoded(raw.substring(LINK_FOLDER.length)) ?: return Name.Outside
            raw.startsWith("/") || raw.contains("://") -> return Name.Outside
            else -> raw
        }
        if (name.isEmpty() || name.contains('/') || name.contains('\u0000') || name.startsWith(".")) return Name.Outside
        if (!name.contains('.')) return Name.Ok("$name.xlsx")
        val stem = name.substringBeforeLast('.')
        if (stem.isEmpty() || stem == "." || stem == "..") return Name.Outside
        // .tsv too, with CSV's one-sheet rules; .xls and .xlt are read and exported, and edited only with --copy (R5 wave 2).
        return if (SheetFiles.isAgentSheet(name)) Name.Ok(name) else Name.Unsupported(name)
    }

    /** The file name, or null when it isn't one directly in Documents. */
    fun fileName(raw: String): String? = (name(raw) as? Name.Ok)?.name

    private sealed interface Resolution {
        data object Outside : Resolution
        data class Found(val file: File) : Resolution
        data class Missing(val file: File) : Resolution
        data class Ambiguous(val names: List<String>) : Resolution
    }

    /** Docs' lookup (B.1): an exact name, else the one that matches ignoring case and normalization; a link only to a file there. */
    private fun resolve(name: String, folder: DocsFolder): Resolution {
        val (match, ambiguous) = DocsCommand.matchName(name, folder.list())
        if (match == null) return if (ambiguous.isEmpty()) Resolution.Missing(File(folder.path, name)) else Resolution.Ambiguous(ambiguous)
        if (folder.kind(match) != DocsFolder.Kind.LINK) return Resolution.Found(File(folder.path, match))
        val target = folder.linkTarget(match)
        if (target?.parentFile != folder.path) return Resolution.Outside
        return Resolution.Found(File(folder.path, target.name))
    }

    private fun outside(raw: String) = invalid("'$raw' is not a spreadsheet directly in /var/senko/shared/Documents.")

    private fun unsupported(name: String) = invalid("'${DocsCard.precomposed(name)}' isn't a spreadsheet Senko opens (.xlsx, .xlsm, .xls, .csv or .tsv).")

    private fun ambiguous(name: String) =
        SheetsAgentFailure("not_found", "'${DocsCard.precomposed(name)}' matches several spreadsheets that differ only in case or accents. Use the exact name.")

    /** An existing spreadsheet, or `not_found`. */
    private fun existing(raw: String, docs: DocsFolder): File {
        val name = when (val n = name(raw)) {
            Name.Outside -> throw outside(raw)
            is Name.Unsupported -> throw unsupported(n.name)
            is Name.Ok -> n.name
        }
        fun missing() = SheetsAgentFailure("not_found", "No spreadsheet '${DocsCard.precomposed(name)}' in /var/senko/shared/Documents.")
        return when (val r = resolve(name, docs)) {
            Resolution.Outside -> throw outside(raw)
            is Resolution.Ambiguous -> throw ambiguous(name)
            is Resolution.Missing -> throw missing()
            is Resolution.Found -> r.file.takeIf { docs.kind(it.name) == DocsFolder.Kind.FILE } ?: throw missing()
        }
    }

    /** `create`'s target: an `.xlsx` name, and the file there when one exists. */
    private fun createTarget(raw: String, docs: DocsFolder): Pair<String, File?> {
        val name = when (val n = name(raw)) {
            Name.Outside -> throw outside(raw)
            is Name.Unsupported -> throw invalid("create makes .xlsx files; '${DocsCard.precomposed(n.name)}' has another extension.")
            is Name.Ok -> n.name
        }
        if (SheetFiles.extension(name) != "xlsx") throw invalid("create makes .xlsx files; '${DocsCard.precomposed(name)}' has another extension.")
        return when (val r = resolve(name, docs)) {
            Resolution.Outside -> throw outside(raw)
            // As iOS: several files equal to the name mean it exists (final review M1).
            is Resolution.Ambiguous -> if (r.names.isNotEmpty()) name to File(docs.path, r.names.first()) else name to null
            is Resolution.Missing -> name to null
            is Resolution.Found -> name to r.file
        }
    }

    private fun exists(name: String) = invalid("'${DocsCard.precomposed(name)}' already exists. Pass --replace to overwrite it, or pick another name.")

    /**
     * The editor for [file], or null when no Sheets screen shows it. A screen that shows it without a workbook to share
     * (opening, closing, read-only) refuses every action, as iOS (final review M3).
     */
    private fun editorFor(file: File, env: SheetsAgentEnvironment): SheetsAgentEditor? {
        env.openEditor(file)?.let { return it }
        if (env.isOpen(file)) throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
        return null
    }

    fun guestPath(file: File) = GUEST_FOLDER + DocsCard.precomposed(file.name)

    /** `senko://shared/Documents/` and the name's UTF-8 bytes, unreserved characters as they are, others `%XX` (agent.md). */
    fun link(file: File) = LINK_FOLDER + DocsCard.percentEncoded(DocsCard.precomposed(file.name))

    private fun title(file: File) = DocsCard.precomposed(file.name).substringBeforeLast('.')

    private fun display(file: File) = DocsCard.precomposed(file.name)

    // Running

    /**
     * The checks before the permission (agent.md "Order of checks"): the arguments and the path. A failure's [Output], or
     * null when the call may go on to the permission. Off the main thread.
     */
    fun precheck(args: List<String>, env: SheetsAgentEnvironment): Output? {
        if (isHelp(args)) return null
        val action = meaningful(args).first()
        return try {
            val parsed = parse(args)
            if (parsed.command == "list") return null
            val docs = env.openDocuments() ?: throw SheetsAgentFailure("engine", "Couldn't open /var/senko/shared/Documents.")
            // A malformed or oversized batch is an argument error; the path comes after it.
            if (parsed.command == "edit" || parsed.command == "create") batch(parsed, env)
            docs.use { folder ->
                if (parsed.command == "create") {
                    // An existing name without --replace is an argument error, refused before the prompt (final review M1).
                    val (_, target) = createTarget(parsed.path, folder)
                    if (target != null && !parsed.has("--replace")) throw exists(target.name)
                } else {
                    existing(parsed.path, folder)
                }
            }
            // A bad --out too (final review M1).
            parsed.values["--out"]?.let { outName(it, parsed.values.getValue("--to")) }
            null
        } catch (failure: SheetsAgentFailure) {
            failure(action, failure)
        } catch (e: Exception) {
            null
        }
    }

    suspend fun run(args: List<String>, env: SheetsAgentEnvironment): Output {
        if (isHelp(args)) return Output(0, "help", null, null, HELP)
        val action = meaningful(args).first()
        return try {
            val parsed = parse(args)
            val docs = env.openDocuments() ?: throw SheetsAgentFailure("engine", "Couldn't open /var/senko/shared/Documents.")
            Output(0, action, docs.use { execute(parsed, env, it) }, null, null)
        } catch (failure: SheetsAgentFailure) {
            failure(action, failure)
        } catch (e: SheetsEngine.BridgeException) {
            failure(action, SheetsAgentFailure.of(e))
        } catch (e: CancellationException) {
            throw e
        } catch (e: OutOfMemoryError) {
            Output(1, action, null, "limit", "This spreadsheet is too large to open here.")
        } catch (e: Exception) {
            // The cause's kind, never its text (which can hold file content): the model and the logs can tell failures apart.
            android.util.Log.w("SheetsAgent", "$action failed", e)
            Output(1, action, null, "engine", "Something went wrong (${e.javaClass.simpleName}). Try again.")
        }
    }

    private suspend fun execute(parsed: Parsed, env: SheetsAgentEnvironment, docs: DocsFolder): JSONObject = when (parsed.command) {
        "list" -> {
            val items = docs.list()
                .filter { SheetFiles.isAgentSheet(it) && docs.kind(it) == DocsFolder.Kind.FILE }
                .map { DocsCard.precomposed(it) to File(docs.path, it) }
                .sortedBy { it.first.lowercase() }
            val array = JSONArray()
            for ((entryName, file) in items) {
                array.put(
                    JSONObject()
                        .put("name", entryName)
                        .put("title", title(file))
                        .put("path", GUEST_FOLDER + entryName)
                        .put("link", link(file))
                        .put("open", env.isOpen(file)),
                )
            }
            JSONObject().put("spreadsheets", array)
        }
        "outline" -> {
            val file = existing(parsed.path, docs)
            JSONObject().put("path", guestPath(file)).put("link", link(file)).also { merge(it, query(file, env, docs) { SheetsAgent.outline(it) }) }
        }
        "read" -> {
            val file = existing(parsed.path, docs)
            val formulas = parsed.has("--formulas")
            JSONObject().put("path", guestPath(file)).also {
                merge(it, query(file, env, docs) { open -> SheetsAgent.read(parsed.values["--sheet"], parsed.values["--range"]?.trim(), formulas, open) })
            }
        }
        "edit" -> edit(parsed, env, docs)
        "create" -> create(parsed, env, docs)
        "open" -> {
            val file = existing(parsed.path, docs)
            when (env.showInEditor(file)) {
                DocsShowResult.SHOWN -> JSONObject().put("path", guestPath(file)).put("title", title(file)).put("opened", true)
                DocsShowResult.ALREADY_OPEN -> JSONObject().put("path", guestPath(file)).put("title", title(file)).put("opened", true).put("already_open", true)
                DocsShowResult.BUSY -> throw SheetsAgentFailure("engine", DocsCommand.BUSY_MESSAGE)
                DocsShowResult.COVERED -> throw SheetsAgentFailure("engine", DocsCommand.COVERED_MESSAGE)
            }
        }
        else -> export(parsed, env, docs)
    }

    private fun merge(into: JSONObject, reply: JSONObject) {
        for (key in reply.keys()) into.put(key, reply.get(key))
    }

    /** The batch text, inline or from `--commands-file`, as given (never re-serialized). */
    private fun batch(parsed: Parsed, env: SheetsAgentEnvironment): String? {
        parsed.values["--commands"]?.let { return SheetsAgent.batch(it) }
        val path = parsed.values["--commands-file"] ?: return null
        val text = env.readInput(path) ?: throw invalid("Couldn't read '$path': give a UTF-8 file of at most 1 MiB.")
        return SheetsAgent.batch(text)
    }

    /**
     * Outline and read: an open file through its editor's session (`"open": true`, the editor's revision), else a headless
     * session, whose reply carries no revision.
     */
    private suspend fun query(file: File, env: SheetsAgentEnvironment, docs: DocsFolder, request: (Boolean) -> JSONObject): JSONObject {
        val editor = editorFor(file, env)
        if (editor != null) {
            return editor.agentSession { SheetsAgent.ask(it, request(true)) } ?: throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
        }
        return headless(file, env, docs) { SheetsAgent.ask(it, request(false)) }.apply {
            remove("revision")
            put("open", false)
        }
    }

    /** Opens [file] from Documents as a headless session (the device's locale set) for [block], then closes it. */
    private suspend fun <T> headless(file: File, env: SheetsAgentEnvironment, docs: DocsFolder, block: suspend (SheetsSession) -> T): T {
        val bytes = try {
            docs.read(file.name, SheetsAgent.MAX_FILE_BYTES)
        } catch (e: Exception) {
            throw SheetsAgentFailure("engine", "Couldn't read '${display(file)}'.")
        }
        return headless(file.name, bytes, env, block)
    }

    /** A headless session of [bytes] named [name], with the device's locale, for [block]; then closed. */
    private suspend fun <T> headless(name: String, bytes: ByteArray, env: SheetsAgentEnvironment, block: suspend (SheetsSession) -> T): T {
        val session = try {
            env.openSession(name, bytes)
        } catch (e: SheetsEngine.BridgeException) {
            throw SheetsAgentFailure.of(e, "'${DocsCard.precomposed(name)}' can't be opened.")
        }
        try {
            // As iOS: a read in the wrong locale would mislead, so a failed locale fails the call (final review M13).
            try {
                session.setLocale(env.localeJson())
            } catch (e: SheetsEngine.BridgeException) {
                throw SheetsAgentFailure.of(e)
            }
            return block(session)
        } finally {
            session.close()
        }
    }

    private suspend fun edit(parsed: Parsed, env: SheetsAgentEnvironment, docs: DocsFolder): JSONObject {
        val file = existing(parsed.path, docs)
        val batch = batch(parsed, env)!!
        if (parsed.has("--copy")) return editCopy(file, batch, env, docs)
        // R5 wave 2: an .xls (or .xlt) is never written: its edits go to a copy, saved as .xlsx.
        if (SheetFiles.isXls(file.name)) throw SheetsAgentFailure("permission", SheetsAgent.XLS_MESSAGE)
        val editor = editorFor(file, env)
        if (editor != null) {
            val outcome = editor.agentEdit(batch, parsed.values["--revision"]?.toLong())
            val sheets = editor.agentSession { sheetCount(it) }
            return changed(file, outcome, sheets, open = true)
        }
        // Not open: --revision is ignored (agent.md "Sessions and revisions"). The edit holds the file until its write is
        // done, so a Sheets screen opening it now waits (agent.md "The file's claim"); taken before any suspension, in the
        // same main-thread step as the check that no screen shows it.
        // A closing screen's last save is waited for, at most 30 s; then the edit is refused as closed (R5 ruling, as iOS).
        return SheetsSaves.claim(file, onTimeout = { throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE) }) {
            headless(file, env, docs) { session ->
                if (SheetsAgent.dropped(session, file).isNotEmpty()) throw SheetsAgentFailure("permission", SheetsAgent.U3_CLOSED_MESSAGE)
                val outcome = SheetsAgentEdits.headless(session, batch, SheetFiles.saveFormat(file), display(file)) { bytes -> replace(docs, file.name, bytes) }
                changed(file, outcome, sheetCount(session), open = false)
            }
        }
    }

    /**
     * `--copy` (the editors' Edit a Copy): the copy's bytes are `SS_SAVE_AS` in the copy's format of the editor session's
     * state for an open file (the editor is never touched), else of a headless session of the file; the edit then runs
     * headless on the copy, written as "‹stem› copy" at the first free name. U-3 never refuses it.
     */
    private suspend fun editCopy(file: File, batch: String, env: SheetsAgentEnvironment, docs: DocsFolder): JSONObject {
        val editor = editorFor(file, env)
        val (format, bytes) = if (editor != null) {
            editor.agentSession { s ->
                val format = SheetFiles.copyFormat(file, s.openWarnings)
                format to save(s, format)
            } ?: throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
        } else {
            headless(file, env, docs) { s ->
                val format = SheetFiles.copyFormat(file, s.openWarnings)
                format to save(s, format)
            }
        }
        val title = SheetFiles.copyTitle(file)
        return headless("$title.$format", bytes, env) { session ->
            var made: File? = null
            val outcome = SheetsAgentEdits.headless(session, batch, format, "$title.$format") { out ->
                made = createUnique(docs, title, format, out)
            }
            changed(made!!, outcome, sheetCount(session), open = false).put("copy", true)
        }
    }

    private suspend fun save(session: SheetsSession, format: String): ByteArray = try {
        session.save(format).bytes
    } catch (e: SheetsEngine.BridgeException) {
        throw SheetsAgentFailure.of(e)
    }

    private suspend fun sheetCount(session: SheetsSession): Int? = runCatching { session.sheets().sheets.size }.getOrNull()

    /** An edit's `data` (agent.md "Actions"): `revision` only for an open file. */
    private fun changed(file: File, outcome: SheetsAgentEdits.Outcome, sheetCount: Int?, open: Boolean): JSONObject {
        val data = JSONObject().put("path", guestPath(file)).put("open", open)
        if (open) data.put("revision", outcome.revision)
        return fill(data, file, outcome, sheetCount)
    }

    private fun fill(data: JSONObject, file: File, outcome: SheetsAgentEdits.Outcome, sheetCount: Int?): JSONObject {
        val card = SheetsCard.fromSummary(guestPath(file), title(file), outcome.summary, sheetCount)
        return data.put("results", outcome.results ?: JSONArray())
            .put("changes", outcome.changes ?: JSONArray())
            .put("summary", outcome.text ?: "")
            .put("card", SheetsCard.fence(card))
            .put("link", link(file))
    }

    private suspend fun create(parsed: Parsed, env: SheetsAgentEnvironment, docs: DocsFolder): JSONObject {
        val (name, target) = createTarget(parsed.path, docs)
        if (target != null) {
            if (!parsed.has("--replace") || docs.kind(target.name) != DocsFolder.Kind.FILE) throw exists(target.name)
            if (env.openEditor(target) != null || env.isOpen(target)) {
                throw SheetsAgentFailure("permission", "'${display(target)}' is open in Sheets. Ask the user to close it first.")
            }
            // --replace writes the file: it holds the file's claim as a headless edit does (agent.md "The file's claim").
            return SheetsSaves.claim(target, onTimeout = { throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE) }) {
                // U-3: --replace of a file whose save would remove content the user hasn't accepted is refused, as edit is.
                val dropped = runCatching { headless(target, env, docs) { SheetsAgent.dropped(it, target) } }.getOrDefault(emptyList())
                if (dropped.isNotEmpty()) throw SheetsAgentFailure("permission", SheetsAgent.U3_CLOSED_MESSAGE)
                createIn(parsed, env, docs, name, target)
            }
        }
        return createIn(parsed, env, docs, name, null)
    }

    /** create's workbook, written as [name] (new) or over [target] (`--replace`). */
    private suspend fun createIn(parsed: Parsed, env: SheetsAgentEnvironment, docs: DocsFolder, name: String, target: File?): JSONObject {
        val commands = batch(parsed, env)
        // --sheet-name renames the first sheet as the batch's first command, so the engine's name check applies.
        val batch = parsed.values["--sheet-name"]?.let { SheetsAgent.withRename(it, commands) } ?: commands
        val session = try {
            env.createSession()
        } catch (e: SheetsEngine.BridgeException) {
            throw SheetsAgentFailure.of(e)
        }
        try {
            try {
                session.setLocale(env.localeJson())
            } catch (e: SheetsEngine.BridgeException) {
                throw SheetsAgentFailure.of(e)
            }
            var file: File? = null
            val write: suspend (ByteArray) -> Unit = { bytes ->
                file = if (target != null) {
                    replace(docs, target.name, bytes)
                    target
                } else {
                    try {
                        docs.create(name, bytes)
                    } catch (e: java.nio.file.FileAlreadyExistsException) {
                        throw invalid("'${DocsCard.precomposed(name)}' already exists. Pass --replace to overwrite it, or pick another name.")
                    }
                    File(docs.path, name)
                }
            }
            val outcome = if (batch != null) {
                SheetsAgentEdits.headless(session, batch, "xlsx", DocsCard.precomposed(name), write)
            } else {
                val bytes = save(session, "xlsx")
                try {
                    write(bytes)
                } catch (e: SheetsAgentFailure) {
                    throw e
                } catch (e: Exception) {
                    throw SheetsAgentFailure("engine", SheetsAgent.writeFailedMessage(DocsCard.precomposed(name)))
                }
                val revision = session.revision()
                // As iOS: no batch, nothing to summarize (summary "").
                SheetsAgentEdits.Outcome(revision, revision, JSONArray(), null)
            }
            val made = file!!
            return fill(JSONObject().put("path", guestPath(made)), made, outcome, sheetCount(session))
        } finally {
            session.close()
        }
    }

    private suspend fun export(parsed: Parsed, env: SheetsAgentEnvironment, docs: DocsFolder): JSONObject {
        val file = existing(parsed.path, docs)
        val format = parsed.values.getValue("--to")
        // The copy goes in Documents at the first free name: --out's (by the <file> rules), else the source's stem.
        val (stem, extension) = parsed.values["--out"]?.let { out -> outName(out, format) } ?: (title(file) to format)
        val sheet = parsed.values["--sheet"]
        val editor = editorFor(file, env)
        val bytes = when {
            // An open file's current state, from its editor's session; a CSV of another sheet goes through a headless
            // session of the editor's .xlsx, so the editor's active sheet never moves.
            editor != null && sheet == null -> editor.agentSession { exportSave(it, format, file) }
                ?: throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
            editor != null -> {
                val state = editor.agentSession { save(it, "xlsx") } ?: throw SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
                headless("${title(file)}.xlsx", state, env) { s -> activate(s, sheet!!, file); exportSave(s, format, file) }
            }
            else -> headless(file, env, docs) { s -> sheet?.let { activate(s, it, file) }; exportSave(s, format, file) }
        }
        val out = createUnique(docs, stem, extension, bytes.bytes)
        val data = JSONObject().put("path", guestPath(file)).put("out", guestPath(out)).put("format", format)
            .put("warnings", SheetsAgent.exportWarnings(bytes.sheetWarnings)).put("link", link(out))
        if (format != "pdf") {
            // The card: a grid read of the exported file's first sheet, its first 5 rows and 4 columns.
            val card = runCatching {
                headless(out.name, bytes.bytes, env) { s ->
                    val read = SheetsAgent.ask(s, JSONObject().put("op", "read").put("sheet", 0).put("range", "A1:D5").put("format", "grid"))
                    SheetsCard.fromRead(guestPath(out), title(out), read, sheetCount(s))
                }
            }.getOrElse { SheetsCard.Card(guestPath(out), title(out), null, null, null, emptyList()) }
            data.put("card", SheetsCard.fence(card))
        }
        return data
    }

    /** What an export saved: its bytes and the save's warnings (the open's, then its own). */
    private class Exported(val bytes: ByteArray, val sheetWarnings: List<com.usesenko.app.office.sheets.core.SheetWarning>)

    private suspend fun exportSave(session: SheetsSession, format: String, file: File): Exported {
        val saved = try {
            session.save(format)
        } catch (e: SheetsEngine.BridgeException) {
            val failure = SheetsAgentFailure.of(e)
            throw SheetsAgentFailure(if (format == "pdf") "engine" else failure.code, failure.message)
        }
        // agent.md "export": SheetsAgent.exportWarnings picks what the copy changed or left out.
        return Exported(saved.bytes, saved.sheetWarnings)
    }

    private suspend fun activate(session: SheetsSession, sheet: String, file: File) {
        val activate = JSONObject().put("id", "sheet.activate").put("params", JSONObject().put("sheet", sheet))
        try {
            session.run(activate.toString(), session.revision())
        } catch (e: SheetsEngine.BridgeException) {
            throw SheetsAgentFailure.of(e, "No sheet '$sheet' in '${display(file)}'.")
        }
    }

    /** An export's `--out` (agent.md): a `<file>` in Documents; no extension gets the format's; another one is `invalid`. */
    private fun outName(raw: String, format: String): Pair<String, String> {
        val name = when {
            raw.startsWith(GUEST_FOLDER) -> raw.substring(GUEST_FOLDER.length)
            raw.startsWith(LINK_FOLDER) -> DocsCommand.percentDecoded(raw.substring(LINK_FOLDER.length)) ?: throw outside(raw)
            raw.startsWith("/") || raw.contains("://") -> throw outside(raw)
            else -> raw
        }
        if (name.isEmpty() || name.contains('/') || name.contains('\u0000') || name.startsWith(".")) throw outside(raw)
        if (!name.contains('.')) return name to format
        val stem = name.substringBeforeLast('.')
        val ext = name.substringAfterLast('.')
        if (stem.isEmpty() || stem == "." || stem == "..") throw outside(raw)
        if (!ext.equals(format, ignoreCase = true)) throw invalid("--out must end in .$format, or have no extension.")
        return stem to format
    }

    /** DocumentStore's naming in [docs]: the first free "Title.ext", "Title 2.ext", … (ignoring case), created exclusively. */
    private fun createUnique(docs: DocsFolder, title: String, extension: String, bytes: ByteArray): File {
        val base = DocumentStore.sanitized(title, extension)
        val taken = docs.list().map { it.lowercase() }.toMutableSet()
        var counter = 1
        while (counter < 10_000) {
            val candidate = (if (counter == 1) base else "$base $counter") + ".$extension"
            counter++
            if (candidate.lowercase() in taken) continue
            try {
                docs.create(candidate, bytes)
                return File(docs.path, candidate)
            } catch (e: java.nio.file.FileAlreadyExistsException) {
                taken += candidate.lowercase()
            } catch (e: Exception) {
                throw SheetsAgentFailure("engine", SheetsAgent.writeFailedMessage(DocsCard.precomposed(candidate)))
            }
        }
        throw SheetsAgentFailure("engine", SheetsAgent.writeFailedMessage("$title.$extension"))
    }

    /**
     * Atomic, through [docs]: a hidden file is written there and renamed over [name]. The rename drops the file's extended
     * attributes, so its Ask Senko id and inode stamp go back on it afterwards (as iOS SheetsDocumentID.write), and the
     * spreadsheet's chat still finds it. Never through a link: the id is read and written only on a plain file.
     */
    private fun replace(docs: DocsFolder, name: String, bytes: ByteArray) {
        val temp = ".senko-sheets-${UUID.randomUUID()}.tmp"
        val target = File(docs.path, name)
        try {
            if (docs.kind(name) == DocsFolder.Kind.DIRECTORY) throw java.io.IOException("$name is a folder")
            val id = if (plainFile(target)) SheetsDocumentId.stored(target) else null
            docs.create(temp, bytes)
            docs.rename(temp, name)
            if (id != null && plainFile(target)) SheetsDocumentId.store(id, target)
        } catch (e: Exception) {
            throw SheetsAgentFailure("engine", SheetsAgent.writeFailedMessage(DocsCard.precomposed(name)))
        } finally {
            runCatching { if (docs.kind(temp) != null) docs.delete(temp) }
        }
    }

    private fun plainFile(file: File): Boolean =
        java.nio.file.Files.isRegularFile(file.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)
}
