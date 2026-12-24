package com.usesenko.app.office.core

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption
import java.util.UUID
import kotlin.coroutines.cancellation.CancellationException

/** A document open in a Senko editor (SPEC.md "Agent tool and Draft with Senko" F). Main thread only. */
interface DocsOpenDocument {
    /** SPEC F.2: commits a pending IME composition and closes find, so an edit is computed on what the user sees. */
    fun prepareForAgent()

    /**
     * The editor's own WordCraft session for this document (null only while it is still opening): the agent's reads,
     * edits and exports run on what the editor shows, and an edit is one "Senko Edit" undo step there.
     */
    val coreSession: DocsCoreSession?
}

/**
 * A document open in the Rust core (`wd_call` 17-26, src/shared/core/include/senko_docs.h). An
 * interface, so the command layer and its JVM tests don't need the native library; the app's
 * implementation is `DocsEngineCore` (office/docs/core). Every write runs at the session's current
 * revision. Refusals are [DocsCoreException].
 */
interface DocsCoreSession {
    /** WD_READ_BLOCKS: `{"format","content","ids"}` as JSON. */
    suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String

    /** WD_OUTLINE: `{"blocks","plainText"}` as JSON. */
    suspend fun outline(): String

    /** WD_PREPARE_AGENT_EDIT: the summary JSON (`{"revision","blocks","plainText","changed"}`) and the
     *  .docx to persist before [commitEdit]. */
    suspend fun prepareAgentEdit(ops: ByteArray): Pair<String, ByteArray>
    suspend fun commitEdit()
    suspend fun cancelEdit()

    /**
     * The agent's edit as one step: prepare, [write] the prepared .docx, then commit (cancel when the write throws)
     * -> the summary JSON. The editor's session runs the three with nothing in between (review I-2: no keystroke lost,
     * no autosave racing the write). A failed write is [DocsAgentWriteException].
     */
    suspend fun applyAgentEdit(ops: ByteArray, write: (ByteArray) -> Unit): String {
        val (summary, docx) = prepareAgentEdit(ops)
        try {
            write(docx)
        } catch (e: Exception) {
            cancelEdit()
            throw DocsAgentWriteException(e)
        }
        commitEdit()
        return summary
    }

    /**
     * `append`: [markdown] after the last block, as one [applyAgentEdit] (the editor's session reads the last block in the
     * same step, so typing there meanwhile can't make it stale).
     */
    suspend fun appendAgentMarkdown(markdown: String, write: (ByteArray) -> Unit): String {
        val ids = JSONObject(readBlocks("markdown", null, null)).getJSONArray("ids")
        val last = if (ids.length() == 0) "start" else ids.getString(ids.length() - 1)
        val ops = JSONArray().put(JSONObject().put("op", "insert_after").put("id", last).put("markdown", markdown))
        return applyAgentEdit(ops.toString().toByteArray(Charsets.UTF_8), write)
    }

    /** WD_MARKDOWN. */
    suspend fun markdown(): String

    /** WD_SET_MARKDOWN: the body becomes the imported Markdown. */
    suspend fun setMarkdown(markdown: String)

    /** WD_SAVE_AS "docx". */
    suspend fun docx(): ByteArray

    /** WD_SAVE_AS "pdf". */
    suspend fun pdf(): ByteArray
    fun close()
}

/** A refusal from the Rust core: its `{code, message}` (and [ids] for `stale_ids`). */
/** The prepared `.docx` couldn't be written to the document's file. */
class DocsAgentWriteException(cause: Throwable) : RuntimeException(cause)

class DocsCoreException(val code: String, message: String, val ids: List<String> = emptyList()) : RuntimeException(message)

enum class DocsShowResult {
    SHOWN, ALREADY_OPEN, BUSY,
    /** Another screen covers the app and the editor can't show over it (B.8): `busy` with [DocsCommand.COVERED_MESSAGE]. */
    COVERED,
}

/**
 * What `senko-docs` needs from the app; tests pass fakes. The handler calls [DocsCommand.run]
 * on `Dispatchers.Main`, so [openDocument] and [showInEditor] run there.
 */
class DocsEnvironment(
    /** The host folder that is `/var/senko/shared/Documents` to the agent. */
    val documentsDir: File,
    /** A template's bytes by name (`OfficeEnvironment.template`). */
    val template: (String) -> ByteArray,
    /** A guest path's UTF-8 text, at most 1 MiB; null when it can't be read. */
    val readInput: (String) -> String?,
    /** A guest path's binary bytes, at most 20 MiB (for `insert_image` `"path"`); null when unreadable. */
    val readBinary: (String) -> ByteArray? = { null },
    /** An `--out` guest path's host file; null when it doesn't resolve. */
    val resolveOutput: (String) -> File?,
    /** The editor showing this document, if any (`OfficeOpenDocuments`). */
    val openDocument: (File) -> DocsOpenDocument?,
    val showInEditor: (File) -> DocsShowResult,
    /**
     * Opens a folder that must really be at that (resolved) path, pinned for every later step;
     * null when it isn't there as expected. The device pins it by descriptor.
     */
    val openFolder: (File) -> DocsFolder? = PathFolder::open,
    /**
     * Opens the Documents folder ([documentsDir]), creating it when missing, pinned for every
     * later step; null when it can't be opened where it belongs. The device walks to it name by
     * name and refuses a link anywhere on the way.
     */
    val openDocuments: () -> DocsFolder? = {
        runCatching { documentsDir.mkdirs() }
        PathFolder.open(documentsDir)
    },
    /** Whether a normalized `--out` guest path is in a folder the user locked (a read-only mount). iOS: isLocked. */
    val isLocked: (String) -> Boolean = { false },
    /**
     * The Rust core: opens file bytes (named for their format). `create`, and `read`, `outline`, `edit`, `append` and
     * `export` on a document no editor has open, run on WordCraft's model here; a document open in the editor goes
     * through the editor's own session. iOS: openCore.
     */
    val openCore: suspend (String, ByteArray) -> DocsCoreSession,
)

/**
 * The `senko-docs` agent command (SPEC.md "Agent tool and Draft with Senko" B). The platform
 * checks the "Documents" permission for writes ([isWrite]) before calling [run], and prints
 * [Output]. iOS mirror: DocsCommand.swift.
 */
object DocsCommand {
    const val TOOL = "senko-docs"
    const val GUEST_FOLDER = "/var/senko/shared/Documents/"
    const val LINK_FOLDER = "senko://shared/Documents/"
    const val WORKSPACE = "/var/senko/workspace/"
    const val BUSY_MESSAGE = "Another document is open in the editor. Ask the user to close it first."
    const val COVERED_MESSAGE = "Another screen is open in Senko, so the editor can't show. Ask the user to close it first."
    /** The most of a document's bytes the command reads (the Office input limit, 128 MiB). */
    const val MAX_DOCUMENT_BYTES = 128L shl 20
    val COMMANDS = listOf("list", "create", "read", "outline", "edit", "append", "export", "open")
    private val WRITES = setOf("create", "edit", "append", "export")
    private val TEMPLATES = listOf("blank", "letter", "resume", "report")
    private val GLOBAL_FLAGS = setOf("--compact", "-q", "--quiet")
    private val FLAGS = mapOf(
        "list" to emptySet(),
        "create" to setOf("--template", "--from-markdown"), "read" to setOf("--format", "--blocks", "--from"), "outline" to emptySet(),
        "edit" to setOf("--ops"), "append" to setOf("--markdown"), "export" to setOf("--to", "--out"), "open" to emptySet(),
    )
    private val INPUT_FLAGS = listOf("--from-markdown", "--markdown", "--ops")

    data class Output(val exit: Int, val action: String, val data: JSONObject?, val code: String?, val message: String?)

    val HELP = """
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
    """.trimIndent()

    // Arguments

    /** The arguments before `--`, which ends the options (B.13). */
    private fun options(args: List<String>) = args.takeWhile { it != "--" }

    private fun isHelp(args: List<String>) = options(args).let { "--help" in it || "-h" in it }

    /** The arguments without the platform's output flags (those after `--` are kept). */
    private fun meaningful(args: List<String>): List<String> {
        val head = options(args)
        return head.filter { it !in GLOBAL_FLAGS } + args.drop(head.size)
    }

    /** `create`, `edit`, `append` and `export` need the "Documents" permission (B.11). */
    fun isWrite(args: List<String>): Boolean {
        if (isHelp(args)) return false
        return meaningful(args).firstOrNull() in WRITES
    }

    /** The platform refuses an argument (a locked folder): `invalid_args` with [message]. */
    class Refused(override val message: String) : Exception(message)

    /** Called once an export's folder is opened, before anything is written (tests swap a link here). */
    @Volatile
    internal var beforeWrite: (() -> Unit)? = null

    private class Failure(val code: String, override val message: String) : Exception(message) {
        val exit: Int get() = if (code == "invalid_args" || code == "outside_documents" || code == "invalid_ops") 2 else 1
    }

    private fun invalidArgs(message: String) = Failure("invalid_args", message)

    private class Parsed(val command: String, val path: String, val options: Map<String, String>)

    private fun parse(args: List<String>): Parsed {
        val rest = meaningful(args)
        val command = rest.first()
        val allowed = FLAGS[command]
            ?: throw invalidArgs("Unknown command '$command'. Valid commands: ${COMMANDS.joinToString(", ")}. Use --help for details.")
        val positionals = mutableListOf<String>()
        val options = mutableMapOf<String, String>()
        var i = 1
        var endOfOptions = false
        while (i < rest.size) {
            val arg = rest[i]
            i++
            if (arg == "--" && !endOfOptions) {
                endOfOptions = true
                continue
            }
            if (endOfOptions || !arg.startsWith("-") || arg == "-") {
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
            if (name !in allowed) throw invalidArgs("Unknown option '$name' for $command. Use --help for details.")
            if (value == null) {
                if (i >= rest.size) throw invalidArgs("$name needs a value.")
                value = rest[i]
                i++
            }
            if (name in options) throw invalidArgs("$name is given more than once.")
            options[name] = value
        }
        if (command == "list") {
            if (positionals.isNotEmpty()) throw invalidArgs("Unexpected argument '${positionals[0]}'. Use --help for details.")
            return Parsed(command, "", options)
        }
        val path = positionals.firstOrNull() ?: throw invalidArgs("$command needs a document path. Use --help for details.")
        if (positionals.size > 1) throw invalidArgs("Unexpected argument '${positionals[1]}'. Use --help for details.")

        for (name in INPUT_FLAGS) {
            if (options[name] == "-") {
                throw invalidArgs("$name takes a guest file path; stdin (-) is not accepted. Write the text to a file first.")
            }
        }
        options["--template"]?.let { if (it !in TEMPLATES) throw invalidArgs("--template must be blank, letter, resume or report.") }
        options["--format"]?.let { if (it != "markdown" && it != "json") throw invalidArgs("--format must be markdown or json.") }
        when {
            command == "edit" && "--ops" !in options -> throw invalidArgs("edit needs --ops <file>.")
            command == "append" && "--markdown" !in options -> throw invalidArgs("append needs --markdown <file>.")
            command == "export" && "--to" !in options -> throw invalidArgs("export needs --to pdf or --to md.")
        }
        options["--to"]?.let { if (it != "pdf" && it != "md") throw invalidArgs("--to must be pdf or md.") }
        return Parsed(command, path, options)
    }

    // Paths (B.1, B.9)

    /** The document's file name for a `<path>`, or null when it isn't directly in the Documents folder. */
    fun fileName(raw: String): String? {
        val name: String = when {
            raw.startsWith(GUEST_FOLDER) -> raw.substring(GUEST_FOLDER.length).takeIf { DocsCard.hasDocxExtension(it) } ?: return null
            raw.startsWith(LINK_FOLDER) ->
                percentDecoded(raw.substring(LINK_FOLDER.length))?.takeIf { DocsCard.hasDocxExtension(it) } ?: return null
            DocsCard.hasDocxExtension(raw) -> raw
            else -> "$raw.docx"
        }
        if (name.contains('/') || name.contains('\u0000')) return null
        val stem = DocsCard.stem(name)
        return if (stem.isEmpty() || stem == "." || stem == "..") null else name
    }

    /** How a `<path>` resolves in the Documents folder (B.1). */
    sealed interface Resolution {
        /** Not a document directly in the folder (`outside_documents`). */
        data object Outside : Resolution
        /** The file on disk. */
        data class Found(val file: File) : Resolution
        /** No such document; `create` uses this file's name. */
        data class Missing(val file: File) : Resolution
        /** No exact match and several matches ignoring case and normalization, as written on disk. */
        data class Ambiguous(val names: List<String>) : Resolution
    }

    data class NameMatch(val match: String?, val ambiguous: List<String>)

    /**
     * An exact match (same code points) first, then the one entry whose NFC, lowercased name
     * equals the request's; several such entries are ambiguous.
     */
    fun matchName(name: String, entries: List<String>): NameMatch {
        entries.firstOrNull { it == name }?.let { return NameMatch(it, emptyList()) }
        val key = lookupKey(name)
        val loose = entries.filter { lookupKey(it) == key }.sortedWith(BY_NFC_UTF8)
        return if (loose.size == 1) NameMatch(loose[0], emptyList()) else NameMatch(null, loose)
    }

    private fun lookupKey(name: String) = DocsCard.precomposed(name).lowercase()

    private fun compareUtf8(a: String, b: String): Int {
        val x = a.toByteArray(Charsets.UTF_8)
        val y = b.toByteArray(Charsets.UTF_8)
        for (k in 0 until minOf(x.size, y.size)) {
            val d = (x[k].toInt() and 0xFF) - (y[k].toInt() and 0xFF)
            if (d != 0) return d
        }
        return x.size - y.size
    }

    /** NFC UTF-8 order, then the names as written. */
    private val BY_NFC_UTF8 = Comparator<String> { a, b ->
        compareUtf8(DocsCard.precomposed(a), DocsCard.precomposed(b)).takeIf { it != 0 } ?: compareUtf8(a, b)
    }

    fun resolve(raw: String, dir: File): Resolution {
        val folder = PathFolder.open(dir) ?: return fileName(raw)?.let { Resolution.Missing(File(dir, it)) } ?: Resolution.Outside
        return when (val r = resolve(raw, folder)) {
            // Spelled with [dir] as given, as before.
            is Resolution.Found -> Resolution.Found(File(dir, r.file.name))
            is Resolution.Missing -> Resolution.Missing(File(dir, r.file.name))
            else -> r
        }
    }

    /** [resolve] in an opened folder: names are listed and links read through it. */
    fun resolve(raw: String, folder: DocsFolder): Resolution {
        val name = fileName(raw) ?: return Resolution.Outside
        val (match, ambiguous) = matchName(name, folder.list())
        if (match == null) return if (ambiguous.isEmpty()) Resolution.Missing(File(folder.path, name)) else Resolution.Ambiguous(ambiguous)
        if (folder.kind(match) != DocsFolder.Kind.LINK) return Resolution.Found(File(folder.path, match))
        // A symbolic link counts only when it resolves to a file directly in the folder.
        val target = folder.linkTarget(match)
        if (target?.parentFile != folder.path) return Resolution.Outside
        return Resolution.Found(File(folder.path, target.name))
    }

    /**
     * B.1: the document's file on disk (or, when there is none, where `create` would put the
     * name), or null (`outside_documents`).
     */
    fun documentUrl(raw: String, dir: File): File? = when (val r = resolve(raw, dir)) {
        Resolution.Outside -> null
        is Resolution.Found -> r.file
        is Resolution.Missing -> r.file
        is Resolution.Ambiguous -> File(dir, fileName(raw)!!)
    }

    /** `senko://shared/Documents/` + the percent-encoded file name. */
    fun link(file: File): String = LINK_FOLDER + DocsCard.percentEncoded(name(file))

    /** The file name as the agent sees it: NFC, as iOS reports it. */
    fun name(file: File): String = DocsCard.precomposed(file.name)

    /** The `senko://` form of a guest path under `/var/senko/`, each segment percent-encoded. */
    fun guestLink(path: String): String? {
        val root = "/var/senko/"
        if (!path.startsWith(root)) return null
        return "senko://" + path.substring(root.length).split("/").joinToString("/") { DocsCard.percentEncoded(it) }
    }

    /** One pass of percent-decoding; null for a bad escape or bytes that aren't UTF-8. */
    fun percentDecoded(text: String): String? {
        val utf8 = text.toByteArray(Charsets.UTF_8)
        val bytes = java.io.ByteArrayOutputStream()
        fun hex(b: Byte): Int? = when (val c = b.toInt().toChar()) {
            in '0'..'9' -> c - '0'
            in 'a'..'f' -> c - 'a' + 10
            in 'A'..'F' -> c - 'A' + 10
            else -> null
        }
        var i = 0
        while (i < utf8.size) {
            if (utf8[i] == '%'.code.toByte()) {
                if (i + 2 >= utf8.size) return null
                val high = hex(utf8[i + 1]) ?: return null
                val low = hex(utf8[i + 2]) ?: return null
                bytes.write(high shl 4 or low)
                i += 3
            } else {
                bytes.write(utf8[i].toInt())
                i++
            }
        }
        return try {
            Charsets.UTF_8.newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
                .decode(ByteBuffer.wrap(bytes.toByteArray())).toString()
        } catch (e: Exception) {
            null
        }
    }

    private fun guestPath(file: File) = GUEST_FOLDER + name(file)

    private fun title(file: File) = DocsCard.stem(name(file))

    // Running

    suspend fun run(args: List<String>, env: DocsEnvironment): Output {
        if (isHelp(args) || meaningful(args).isEmpty()) return Output(0, "help", null, null, HELP)
        val action = meaningful(args).first()
        return try {
            Output(0, action, execute(parse(args), env), null, null)
        } catch (refused: Refused) {
            Output(2, action, null, "invalid_args", refused.message)
        } catch (failure: Failure) {
            Output(failure.exit, action, null, failure.code, failure.message)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Output(1, action, null, "io_error", "Something went wrong.")
        }
    }

    private suspend fun execute(parsed: Parsed, env: DocsEnvironment): JSONObject {
        // B.1 and the Documents folder, opened once: every read and write there goes through it.
        val docs = env.openDocuments() ?: throw Failure("io_error", "Couldn't open /var/senko/shared/Documents.")
        return docs.use { execute(parsed, env, it) }
    }

    private suspend fun execute(parsed: Parsed, env: DocsEnvironment, docs: DocsFolder): JSONObject {
        if (parsed.command == "list") {
            val items = docs.list()
                .filter { DocsCard.hasDocxExtension(it) && docs.kind(it) == DocsFolder.Kind.FILE }
                .map { DocsCard.precomposed(it) to File(docs.path, it) }
                .sortedBy { it.first.lowercase() }
            val array = JSONArray()
            for ((entryName, file) in items) {
                array.put(
                    JSONObject()
                        .put("name", entryName)
                        .put("title", DocsCard.stem(entryName))
                        .put("path", GUEST_FOLDER + entryName)
                        .put("link", link(file))
                        .put("open", env.openDocument(file) != null),
                )
            }
            return JSONObject().put("documents", array)
        }
        val file = when (val r = resolve(parsed.path, docs)) {
            Resolution.Outside -> throw Failure(
                "outside_documents",
                "'${parsed.path}' is not a document directly in /var/senko/shared/Documents. senko-docs works only there: copy the file in first.",
            )
            is Resolution.Found -> r.file
            is Resolution.Missing -> r.file
            is Resolution.Ambiguous -> {
                if (parsed.command != "create") {
                    throw Failure(
                        "not_found",
                        "'${parsed.path}' matches several documents that differ only in case: " +
                            "${r.names.joinToString(", ") { DocsCard.precomposed(it) }}. Use the exact name.",
                    )
                }
                File(docs.path, fileName(parsed.path)!!)
            }
        }
        if (parsed.command != "create" && docs.kind(file.name) != DocsFolder.Kind.FILE) {
            throw Failure("not_found", "No document '${name(file)}' in /var/senko/shared/Documents.")
        }
        val inputs = mutableMapOf<String, String>()
        for (name in INPUT_FLAGS) {
            val path = parsed.options[name] ?: continue
            inputs[name] = env.readInput(path)
                ?: throw invalidArgs("Can't read $path: it must be an existing UTF-8 file of at most 1 MiB.")
        }

        when (parsed.command) {
            "create" -> return createOnCore(parsed, fileName(parsed.path)!!, inputs["--from-markdown"], env, docs, env.openCore)
            "open" -> return open(file, env)
        }

        // A document open in the editor: the editor's own session (not closed here).
        env.openDocument(file)?.coreSession?.let { return onSession(parsed, file, inputs, env, docs, it) }
        return onCore(parsed, file, inputs, env, docs, env.openCore)
    }

    // On the Rust core.

    /** The fields `create`, `edit` and `append` share, from the core's body size and plain text. */
    private fun changed(file: File, plainText: String, blocks: Int): JSONObject {
        val path = guestPath(file)
        return JSONObject().put("path", path).put("title", title(file)).put("link", link(file))
            .put("card", DocsCard.fence(path, title(file), plainText)).put("blocks", blocks)
    }

    /** The core's agent-edit refusals as the command's errors (B.12): `stale_ids` gets its ids after
     *  the message; anything else is the command's generic failure. */
    private suspend fun <T> core(work: suspend () -> T): T = try {
        work()
    } catch (e: DocsCoreException) {
        when (e.code) {
            "stale_ids" -> throw Failure(e.code, "${e.message}: ${e.ids.joinToString(", ")}")
            // busy: Ask Senko holds the open document for another chat's message (DocsEditorHost); conflict: its file
            // changed outside Senko while Ask held it.
            "invalid_ops", "protected_block", "unknown_style", "busy", "conflict" -> throw Failure(e.code, e.message.orEmpty())
            else -> throw e
        }
    }

    /** Document [file] in [docs], opened in the core. A file the core refuses is `unsupported`. */
    private suspend fun openOnCore(docs: DocsFolder, file: File, openCore: suspend (String, ByteArray) -> DocsCoreSession): DocsCoreSession {
        val bytes = try {
            docs.read(file.name, MAX_DOCUMENT_BYTES)
        } catch (e: Exception) {
            throw Failure("io_error", "Couldn't read '${name(file)}'.")
        }
        return try {
            openCore("document.docx", bytes)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw Failure("unsupported", "'${name(file)}' can't be opened: it isn't a Word (.docx) document, or it is encrypted.")
        }
    }

    /** `read`, `outline`, `edit`, `append` and `export` on a document no editor has open. */
    private suspend fun onCore(
        parsed: Parsed, file: File, inputs: Map<String, String>, env: DocsEnvironment, docs: DocsFolder,
        openCore: suspend (String, ByteArray) -> DocsCoreSession,
    ): JSONObject {
        val session = openOnCore(docs, file, openCore)
        try {
            return onSession(parsed, file, inputs, env, docs, session)
        } finally {
            session.close()
        }
    }

    /** `read`, `outline`, `edit`, `append` and `export` on a core session (the caller closes it, or the editor owns it). */
    private suspend fun onSession(
        parsed: Parsed, file: File, inputs: Map<String, String>, env: DocsEnvironment, docs: DocsFolder, session: DocsCoreSession,
    ): JSONObject {
        return when (parsed.command) {
            "read" -> {
                val format = parsed.options["--format"] ?: "markdown"
                val blocks = parsed.options["--blocks"]?.let { list ->
                    val wanted = list.split(",").map { DocsCard.trimmed(it) }.filter { it.isNotEmpty() }
                    if (wanted.isEmpty()) throw invalidArgs("--blocks needs block ids, separated by commas.")
                    wanted
                }
                val from = parsed.options["--from"]?.let { id ->
                    DocsCard.trimmed(id).ifEmpty { throw invalidArgs("--from needs a block id.") }
                }
                val read = JSONObject(core { session.readBlocks(format, blocks, from) })
                JSONObject().put("path", guestPath(file)).put("title", title(file)).put("format", format)
                    .put("content", read.get("content"))
                    .also { out -> if (read.has("next")) out.put("next", read.get("next")) }
            }
            "outline" -> {
                val outline = JSONObject(core { session.outline() })
                JSONObject().put("path", guestPath(file)).put("title", title(file)).put("blocks", outline.getJSONArray("blocks"))
            }
            "edit", "append" -> {
                // Atomic, with the document's stable id put back on it (DocsDocumentId).
                val writeFile: (ByteArray) -> Unit = { docx -> OfficeDocumentId.docs.keeping(File(docs.path, file.name)) { replace(docs, file.name, docx) } }
                val summaryJson = try {
                    if (parsed.command == "edit") {
                        val opsBytes = resolveImagePaths(inputs.getValue("--ops"), env.readBinary)
                        core { session.applyAgentEdit(opsBytes, writeFile) }
                    } else {
                        core { session.appendAgentMarkdown(inputs.getValue("--markdown"), writeFile) }
                    }
                } catch (e: DocsAgentWriteException) {
                    throw Failure("io_error", "Couldn't write '${name(file)}'.")
                }
                val summary = JSONObject(summaryJson)
                changed(file, summary.optString("plainText"), summary.optInt("blocks"))
                    .put("changed", summary.optJSONArray("changed") ?: JSONArray())
            }
            else -> export(file, parsed.options, env, docs) {
                if (parsed.options["--to"] == "pdf") core { session.pdf() } else session.markdown().toByteArray(Charsets.UTF_8)
            }
        }
    }

    /** Resolves any `insert_image` op carrying a sandbox `"path"` into base64 `"data"`. */
    private fun resolveImagePaths(opsText: String, readBinary: (String) -> ByteArray?): ByteArray {
        val trimmed = opsText.trimStart()
        val rawBytes = opsText.toByteArray(Charsets.UTF_8)
        val wrapped: JSONObject?
        val list: JSONArray = try {
            if (trimmed.startsWith("[")) {
                wrapped = null
                JSONArray(opsText)
            } else if (trimmed.startsWith("{")) {
                val obj = JSONObject(opsText)
                wrapped = obj
                obj.optJSONArray("ops") ?: return rawBytes
            } else {
                return rawBytes
            }
        } catch (_: Exception) {
            return rawBytes
        }
        var changed = false
        for (i in 0 until list.length()) {
            val op = list.optJSONObject(i) ?: continue
            if (op.optString("op") != "insert_image") continue
            if (op.has("data") && !op.isNull("data")) continue
            val path = op.optString("path").takeIf { it.isNotEmpty() } ?: continue
            val bytes = readBinary(path)
                ?: throw invalidArgs("op ${i + 1}: can't read image $path: it must be an existing file of at most 20 MiB in the sandbox.")
            op.put("data", java.util.Base64.getEncoder().encodeToString(bytes))
            op.remove("path")
            changed = true
        }
        if (!changed) return rawBytes
        return (wrapped?.toString() ?: list.toString()).toByteArray(Charsets.UTF_8)
    }

    /** B.3 on the core: the template's body becomes the imported Markdown (one empty paragraph when
     *  it has no blocks; the section properties stay), built before anything is written. */
    private suspend fun createOnCore(
        parsed: Parsed, name: String, markdown: String?, env: DocsEnvironment, docs: DocsFolder,
        openCore: suspend (String, ByteArray) -> DocsCoreSession,
    ): JSONObject {
        val templateName = parsed.options["--template"] ?: "blank"
        var bytes = try {
            env.template(templateName)
        } catch (e: Exception) {
            throw Failure("io_error", "The $templateName template is missing.")
        }
        if (markdown != null) {
            bytes = try {
                val session = openCore("$templateName.docx", bytes)
                try {
                    session.setMarkdown(markdown)
                    session.docx()
                } finally {
                    session.close()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                throw Failure("io_error", "Couldn't create '$name'.")
            }
        }
        val file = try {
            createUnique(docs, DocsCard.stem(name), bytes)
        } catch (e: Exception) {
            throw Failure("io_error", "Couldn't create '$name'.")
        }
        val session = openOnCore(docs, file, openCore)
        val outline = try {
            JSONObject(session.outline())
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw Failure("io_error", "Couldn't read '${name(file)}'.")
        } finally {
            session.close()
        }
        val plainText = outline.optString("plainText")
        return changed(file, plainText, outline.optJSONArray("blocks")?.length() ?: 0).put("words", DocsCard.words(plainText))
    }

    /**
     * DocumentStore's naming (the first free "Title", "Title 2", …, ignoring case) in [docs]:
     * each name is created exclusively, so an existing document is never replaced.
     */
    private fun createUnique(docs: DocsFolder, title: String, bytes: ByteArray): File {
        val base = DocumentStore.sanitized(title)
        val taken = docs.list().map { it.lowercase() }.toMutableSet()
        var counter = 1
        while (counter < 10_000) {
            val candidate = (if (counter == 1) base else "$base $counter") + ".docx"
            counter++
            if (candidate.lowercase() in taken) continue
            try {
                docs.create(candidate, bytes)
                return File(docs.path, candidate)
            } catch (e: java.nio.file.FileAlreadyExistsException) {
                taken += candidate.lowercase()
            }
        }
        throw java.io.IOException("No free name for $title")
    }

    private fun open(file: File, env: DocsEnvironment): JSONObject = when (env.showInEditor(file)) {
        DocsShowResult.SHOWN -> JSONObject().put("path", guestPath(file)).put("title", title(file)).put("opened", true)
        DocsShowResult.ALREADY_OPEN ->
            JSONObject().put("path", guestPath(file)).put("title", title(file)).put("opened", true).put("already_open", true)
        DocsShowResult.BUSY -> throw Failure("busy", BUSY_MESSAGE)
        DocsShowResult.COVERED -> throw Failure("busy", COVERED_MESSAGE)
    }

    private suspend fun export(
        file: File, options: Map<String, String>, env: DocsEnvironment, docs: DocsFolder, render: suspend () -> ByteArray,
    ): JSONObject {
        val format = options.getValue("--to")
        val out = options["--out"] ?: "$WORKSPACE${title(file)}.$format"
        fun intoDocuments() = invalidArgs(
            "Can't write to $out: exports don't go in /var/senko/shared/Documents. Use a path such as $WORKSPACE${title(file)}.$format.",
        )
        // `..` can't detour into Documents: the check is on the path with `.` and `..` collapsed.
        if ((normalizedGuestPath(out) + "/").startsWith(GUEST_FOLDER)) throw intoDocuments()
        // A folder the user locked (a read-only mount) is never written, as file_write refuses it.
        fun locked() = invalidArgs("Can't write to $out: that folder is locked (read-only). Use a path such as $WORKSPACE${title(file)}.$format.")
        if (env.isLocked(normalizedGuestPath(out))) throw locked()
        // B.7: an export never lands in the Documents folder, so it can't replace a document.
        val documents = env.documentsDir.canonicalPath + File.separator
        fun target(): File {
            // The platform also refuses a path that is locked once resolved (a link into a locked mount).
            val resolved = try {
                env.resolveOutput(out)
            } catch (e: Refused) {
                throw locked()
            }
            val target = resolved?.takeIf { it.absoluteFile.parentFile?.isDirectory == true }
                ?: throw invalidArgs("Can't write to $out: use a path in an existing folder, such as $WORKSPACE${title(file)}.$format.")
            if ((target.absoluteFile.parentFile.canonicalPath + File.separator).startsWith(documents)) throw intoDocuments()
            return target
        }
        // Checked before the (possibly long) rendering, so a bad --out fails fast...
        val checked = target()
        val bytes = try {
            render()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw Failure("io_error", "Couldn't export '${name(file)}' to $out.")
        }
        // ...and resolved again right before writing: a link swapped in meanwhile is never followed.
        val resolved = target()
        if (resolved.absoluteFile != checked.absoluteFile) throw Failure("io_error", "Couldn't export '${name(file)}' to $out.")
        // The folder as resolved, pinned: the write goes there or nowhere, whatever is swapped in meanwhile.
        val folder = env.openFolder(resolved.absoluteFile.parentFile) ?: throw Failure("io_error", "Couldn't export '${name(file)}' to $out.")
        try {
            folder.use {
                if (it.path == docs.path || it.path.path.startsWith(docs.path.path + File.separator)) throw intoDocuments()
                beforeWrite?.invoke()
                if (options["--out"] == null) replaceDefaultExport(it, resolved.name, bytes) else replace(it, resolved.name, bytes)
            }
        } catch (e: Failure) {
            throw e
        } catch (e: Exception) {
            throw Failure("io_error", "Couldn't export '${name(file)}' to $out.")
        }
        val data = JSONObject().put("path", guestPath(file)).put("out", out)
        guestLink(out)?.let { data.put("link", it) }
        return data
    }

    /**
     * Writes [bytes] to [name] in [folder]: a new hidden file (created exclusively, never through a
     * link) renamed over [name]. Only a file is replaced; a folder there is left alone. A link at
     * [name] is replaced, never followed.
     */
    private fun replace(folder: DocsFolder, name: String, bytes: ByteArray) {
        if (folder.kind(name) == DocsFolder.Kind.DIRECTORY) throw java.io.IOException("$name is a folder")
        val temp = ".senko-docs-${UUID.randomUUID()}.tmp"
        try {
            folder.create(temp, bytes)
            folder.rename(temp, name)
        } finally {
            runCatching { if (folder.kind(temp) != null) folder.delete(temp) }
        }
    }

    /**
     * The default export (`/var/senko/workspace/NAME.ext`, B.7) replaces the earlier one, also when
     * that one's name differs from NAME only in case or normalization (the document was renamed).
     * Only a regular file is ever replaced or removed: anything else at the target (a folder, a
     * link) is left untouched and the export fails, removing nothing. iOS mirror: replaceDefaultExport.
     */
    private fun replaceDefaultExport(folder: DocsFolder, name: String, bytes: ByteArray) {
        val kind = folder.kind(name)
        if (kind != null && kind != DocsFolder.Kind.FILE) throw java.io.IOException("$name is not a file")
        val temp = ".senko-docs-${UUID.randomUUID()}.tmp"
        try {
            folder.create(temp, bytes)
            val key = lookupKey(name)
            for (sibling in folder.list()) {
                if (sibling == name || sibling == temp || lookupKey(sibling) != key) continue
                if (folder.kind(sibling) == DocsFolder.Kind.FILE) folder.delete(sibling)
            }
            folder.rename(temp, name)
        } finally {
            runCatching { if (folder.kind(temp) != null) folder.delete(temp) }
        }
    }

    /**
     * An absolute guest path with `.` and `..` collapsed against `/`, never above it; empty
     * segments dropped. A relative path is returned as is. iOS mirror: normalizedGuestPath.
     */
    fun normalizedGuestPath(path: String): String {
        if (!path.startsWith("/")) return path
        val parts = ArrayDeque<String>()
        for (part in path.split('/')) {
            when (part) {
                "", "." -> continue
                ".." -> parts.removeLastOrNull()
                else -> parts.addLast(part)
            }
        }
        return "/" + parts.joinToString("/")
    }
}
