package com.usesenko.app.code.core

import java.util.UUID
import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

// Kotlin twins of the engine's JSON (src/shared/core/include/senko_code.h) and Code's app-data records. Positions are
// {line, col}, col in UTF-16 code units, as the engine counts them. iOS twin: Code/Core/CodeTypes.swift.

/** The JSON Code reads and writes: engine answers and app data. Requests to the engine never carry unknown fields. */
internal val codeJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    encodeDefaults = true
}

/** A project's stable id (an extended attribute on its folder, see [CodeStore]); a UUID string. */
@Serializable
@JvmInline
value class CodeProjectId(val raw: String) {
    override fun toString() = raw

    companion object {
        fun random() = CodeProjectId(UUID.randomUUID().toString())
    }
}

/** Where a project lives: a folder directly in Code's library, by name, or a folder the user opened, by POSIX path. */
@Serializable
sealed interface CodeProjectLocation {
    @Serializable
    @SerialName("library")
    data class Library(val name: String) : CodeProjectLocation

    @Serializable
    @SerialName("folder")
    data class Folder(val path: String) : CodeProjectLocation
}

/** One recent project, as the registry in app data keeps it; [lastOpened] in epoch milliseconds. */
@Serializable
data class CodeRecent(
    val id: CodeProjectId,
    val title: String,
    val location: CodeProjectLocation,
    val lastOpened: Long,
    val isGit: Boolean,
    /** The name a library project took while it was open: its folder has it once nobody holds the project. */
    val pendingName: String? = null,
)

@Serializable
data class CodePos(val line: Int, val col: Int) : Comparable<CodePos> {
    override fun compareTo(other: CodePos): Int = if (line != other.line) line.compareTo(other.line) else col.compareTo(other.col)
}

/** A selection; `anchor == head` for a caret. */
@Serializable
data class CodeSel(val anchor: CodePos, val head: CodePos) {
    val start: CodePos get() = minOf(anchor, head)
    val end: CodePos get() = maxOf(anchor, head)
    val isCaret: Boolean get() = anchor == head

    companion object {
        fun caret(at: CodePos) = CodeSel(at, at)
    }
}

/** A saved tab. [lastUsed] is its recency ([CodeTab.lastUsed]), so the tab limit closes the right tab after a relaunch; 0 when unknown. */
@Serializable
data class CodeTabState(val path: String, val selections: List<CodeSel>, val scrollLine: Int, val lastUsed: Long = 0)

/**
 * A project's editor state (tabs, cursors, tree, quick open's recent files and panes), kept in app data, never in the
 * project folder. A field missing from a state written by an earlier build takes its default.
 */
@Serializable
data class CodeProjectState(
    val tabs: List<CodeTabState> = emptyList(),
    val activeTab: Int? = null,
    val expandedFolders: List<String> = emptyList(),
    val paneWidths: Map<String, Double> = emptyMap(),
    /** Files opened in a tab, newest first. */
    val recentFiles: List<String> = emptyList(),
    /** The mode shown ([CodePhoneTab] name, lower case). An earlier build's `senko`, or none, is the editor with Senko's panel open. */
    val phoneTab: String? = null,
    /** Files hidden in the wide layout. */
    val filesHidden: Boolean = false,
    /** Senko's panel is open; null in a state an earlier build wrote ([CodeStateSaver.senkoOpen]). */
    val senkoOpen: Boolean? = null,
)

/** SE_FIND_FILES: a file quick open found; [hits] are the UTF-16 offsets in [path] of the matched characters. */
@Serializable
data class CodeFileHit(val path: String, val score: Long, val hits: List<Int>)

@Serializable
enum class CodeFileKind {
    @SerialName("text") TEXT,
    @SerialName("readOnly") READ_ONLY,
    @SerialName("binary") BINARY,
}

/** SE_OPEN_FILE / SE_INFO. */
@Serializable
data class CodeBufferInfo(
    val buffer: Long,
    val path: String,
    val revision: Long,
    val kind: CodeFileKind,
    val reason: String? = null,
    /** Why a read-only file is: `tooLarge` or `longLine` (the engine's codes; [reason] is its English). */
    val readOnlyReason: String? = null,
    val lineCount: Int,
    val lineEnding: String,
    val dirty: Boolean,
    val language: String,
)

/** One highlighted range of a line, in UTF-16 columns; [scope] indexes the session's scopes. JSON: `[start,end,scope]`. */
@Serializable(with = CodeSpan.Wire::class)
data class CodeSpan(val start: Int, val end: Int, val scope: Int) {
    internal object Wire : KSerializer<CodeSpan> {
        private val row = ListSerializer(Int.serializer())
        override val descriptor: SerialDescriptor = row.descriptor
        override fun serialize(encoder: Encoder, value: CodeSpan) = row.serialize(encoder, listOf(value.start, value.end, value.scope))
        override fun deserialize(decoder: Decoder): CodeSpan {
            val values = row.deserialize(decoder)
            require(values.size == 3) { "span" }
            return CodeSpan(values[0], values[1], values[2])
        }
    }
}

/**
 * One line of SE_LINES. [styled] false: the engine's parse of this revision isn't done yet, so [spans] is empty (ask
 * again; never keep it as final). [length]: the line was cut at the request's `maxCols` and is this long in all (UTF-16).
 */
@Serializable
data class CodeStyledLine(val text: String, val spans: List<CodeSpan>, val styled: Boolean = true, val length: Int? = null) {
    /** Cut for drawing ([length] is the whole line's). */
    val isCut: Boolean get() = length != null
}

/** SE_SAVE: the revision on disk now, the buffer's current one, and whether the text still differs from the file. */
@Serializable
data class CodeSaveResult(val savedRevision: Long, val revision: Long, val dirty: Boolean)

/** An editor command (SE_COMMAND's `command`): `{"insert":{"text":s}}`, `{"insertPair":{"open":s,"close":s}}` or a name. */
sealed interface CodeCommand {
    data class Insert(val text: String) : CodeCommand

    /** Both around every selection, or at every caret with the caret between them (the bar's bracket keys). */
    data class InsertPair(val open: String, val close: String) : CodeCommand

    enum class Named(val wire: String) : CodeCommand {
        /** The indent unit at every caret; Indent with any selection (the bar's Tab). */
        INSERT_TAB("insertTab"),
        NEW_LINE("newLine"),
        DELETE_BACKWARD("deleteBackward"),
        DELETE_FORWARD("deleteForward"),
        DELETE_WORD_BACKWARD("deleteWordBackward"),
        INDENT("indent"),
        OUTDENT("outdent"),
        TOGGLE_LINE_COMMENT("toggleLineComment"),
        MOVE_LINE_UP("moveLineUp"),
        MOVE_LINE_DOWN("moveLineDown"),
        DUPLICATE_LINE("duplicateLine"),
        SELECT_NEXT_MATCH("selectNextMatch"),
        EXPAND_SELECTION("expandSelection"),
        SELECT_ALL("selectAll"),
    }

    fun json(): JsonElement = when (this) {
        is Insert -> buildJsonObject { putJsonObject("insert") { put("text", text) } }
        is InsertPair -> buildJsonObject { putJsonObject("insertPair") { put("open", open); put("close", close) } }
        is Named -> JsonPrimitive(wire)
    }
}

/** What the editor sends for committed input: the engine's command (the name iOS and the plan use). */
typealias CodeEditorCommand = CodeCommand

data class CodeCommandRequest(val buffer: Long, val revision: Long, val selections: List<CodeSel>, val command: CodeCommand) {
    fun json(): ByteArray = buildJsonObject {
        put("buffer", buffer)
        put("revision", revision)
        put("selections", codeJson.encodeToJsonElement(ListSerializer(CodeSel.serializer()), selections))
        put("command", command.json())
    }.toString().toByteArray(Charsets.UTF_8)
}

/** Lines `first until first+removed` of the old text are now `first until first+inserted`. */
@Serializable
data class CodeLineChange(val first: Int, val removed: Int, val inserted: Int)

@Serializable
data class CodeCommandResult(val revision: Long, val selections: List<CodeSel>, val changed: CodeLineChange? = null)

/** SE_EDIT: one replacement; [start]..[end] in the buffer's text (UTF-16 columns), as the engine counts them. */
@Serializable
data class CodeTextEdit(val start: CodePos, val end: CodePos, val text: String)

/** Who made an edit: the person typing, or Senko (a Senko edit is always an undo step of its own). */
@Serializable
enum class CodeOrigin {
    @SerialName("user") USER,
    @SerialName("senko") SENKO,
}

/** SE_TEXT_DIFF: a line diff of two texts. */
@Serializable
data class CodeTextDiff(val hunks: List<CodeHunk>, val added: Int, val removed: Int, val truncated: Boolean)

/**
 * One change of a diff: [old] (from 0-based line [oldStart] of the old text) became [new] (from line [newStart]), with
 * up to the asked-for context lines [before] and [after].
 */
@Serializable
data class CodeHunk(
    val oldStart: Int,
    val newStart: Int,
    val old: List<String>,
    val new: List<String>,
    val before: List<String>,
    val after: List<String>,
)

/**
 * What SE_CLASSIFY_COMMAND finds in a shell command, the engine's names. Anything this build doesn't know reads as
 * [UNPARSED] (asks), never as free.
 */
@Serializable(with = CodeRisk.Wire::class)
enum class CodeRisk(val wire: String) {
    COMMIT("commit"), PUSH("push"), OPEN_PR("openPr"), DELETE_FILES("deleteFiles"), REWRITE_HISTORY("rewriteHistory"),
    INSTALL_PACKAGES("installPackages"), UNPARSED("unparsed");

    object Wire : KSerializer<CodeRisk> {
        override val descriptor: SerialDescriptor = String.serializer().descriptor
        override fun serialize(encoder: Encoder, value: CodeRisk) = encoder.encodeString(value.wire)
        override fun deserialize(decoder: Decoder): CodeRisk {
            val raw = decoder.decodeString()
            return entries.firstOrNull { it.wire == raw } ?: UNPARSED
        }
    }
}

/** SE_LIST_DIR: one level, folders first. */
@Serializable
data class CodeEntry(val path: String, val dir: Boolean, val ignored: Boolean)

/** SE_RESCAN. */
@Serializable
data class CodeChange(val kind: Kind, val path: String) {
    @Serializable
    enum class Kind {
        @SerialName("created") CREATED,
        @SerialName("modified") MODIFIED,
        @SerialName("deleted") DELETED,
    }
}

/** A search (SE_SEARCH, SE_FIND, SE_REPLACE_ALL). */
@Serializable
data class CodeQuery(
    val pattern: String,
    val regex: Boolean = false,
    val caseSensitive: Boolean = false,
    val wholeWord: Boolean = false,
    val include: List<String> = emptyList(),
    val exclude: List<String> = emptyList(),
)

/** SE_FIND: one match in a buffer; [replacement] is what a replace would put there, when asked with one. */
@Serializable
data class CodeFindMatch(val start: CodePos, val end: CodePos, val replacement: String? = null)

/**
 * SE_SEARCH: one match in a file on disk. [line] counts from 0; [start] and [end] are UTF-16 columns in [preview] (the
 * line, cut to its first 1 KiB); [replacement] as for [CodeFindMatch] (null past the preview).
 */
@Serializable
data class CodeSearchMatch(val path: String, val line: Int, val start: Int, val end: Int, val preview: String, val replacement: String? = null)

/** A file's time (milliseconds, or finer where the file system has it) and size on disk, as a project replace compares them. */
data class CodeDiskStamp(val modified: Long, val size: Long)

/** Part of a project search's answer, in path order; [stamps] are the disk stamps of its files when it was read. */
data class CodeSearchPage(
    val matches: List<CodeSearchMatch>,
    val truncated: Boolean,
    val stamps: Map<String, CodeDiskStamp> = emptyMap(),
    /** Files not read because they are reached through a link (the engine's `skipped`; final on the last page). */
    val skipped: Int = 0,
)

/** SE_REPLACE_ALL: a file that changed. An open file's [buffer] and new revision; a closed one has revision 0. */
@Serializable
data class CodeReplaced(val path: String, val revision: Long, val buffer: Long? = null, val changed: CodeLineChange? = null)

@Serializable
enum class CodeClonePhase {
    @SerialName("connecting") CONNECTING,
    @SerialName("receiving") RECEIVING,
    @SerialName("resolving") RESOLVING,
    @SerialName("checkingOut") CHECKING_OUT,
    @SerialName("done") DONE,
    @SerialName("failed") FAILED,
}

/** A clone's failure by the engine's code ([wire]); a code this build doesn't know (a later engine) reads as [OTHER]. */
@Serializable(with = CodeCloneFailureSerializer::class)
enum class CodeCloneFailure(val wire: String) {
    NETWORK("network"),
    AUTH_REQUIRED("authRequired"),
    NOT_FOUND("notFound"),
    TLS("tls"),
    UNSUPPORTED_URL("unsupportedUrl"),
    TOO_LARGE("tooLarge"),
    NAME_TAKEN("nameTaken"),
    CANCELLED("cancelled"),
    IO("io"),
    /** SSH clones (Task 6b): the machine's host key isn't pinned yet, or differs from the pin. */
    HOST_KEY_UNKNOWN("hostKeyUnknown"),
    HOST_KEY_CHANGED("hostKeyChanged"),
    /** A code this build doesn't know: a general sentence. */
    OTHER("other"),
    ;

    companion object {
        fun of(wire: String): CodeCloneFailure = entries.firstOrNull { it.wire == wire } ?: OTHER
    }
}

internal object CodeCloneFailureSerializer : kotlinx.serialization.KSerializer<CodeCloneFailure> {
    override val descriptor = kotlinx.serialization.descriptors.PrimitiveSerialDescriptor(
        "CodeCloneFailure", kotlinx.serialization.descriptors.PrimitiveKind.STRING)
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: CodeCloneFailure) = encoder.encodeString(value.wire)
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder) = CodeCloneFailure.of(decoder.decodeString())
}

/** How a clone signs in: anonymous (null), or with the GitHub token from the integration (`"auth":"github"`). */
enum class CodeCloneAuth(val wire: String) { GITHUB("github") }

/** SE_CLONE_POLL / SE_CLONE_CANCEL. */
@Serializable
data class CodeCloneState(
    val phase: CodeClonePhase,
    val receivedBytes: Long = 0,
    val objects: Long = 0,
    val totalObjects: Long = 0,
    val failure: CodeCloneFailure? = null,
    val path: String? = null,
)

/** Opening a SAF tree: in place when it has a POSIX path, else it can only be copied into the library. */
sealed interface CodeOpenFolder {
    data class Opened(val recent: CodeRecent) : CodeOpenFolder

    /** "This folder can't be opened in place": offer Copy into Code. */
    data object CopyNeeded : CodeOpenFolder
}

/** What Code's operations fail with (thrown as [CodeFailureException]). No user-facing text: the UI maps each case. */
sealed interface CodeFailure {
    data object InvalidPath : CodeFailure
    data object InvalidName : CodeFailure
    data object NameTaken : CodeFailure
    data object Stale : CodeFailure
    data object DiskChanged : CodeFailure
    data object NotOpen : CodeFailure
    data object ReadOnly : CodeFailure
    data object Binary : CodeFailure
    data object Limit : CodeFailure
    /** A rename or delete of a file being saved: nothing was done; try again in a moment. */
    data object Busy : CodeFailure
    /** Another workspace already has the project open (a second window, a double tap). */
    data object OpenElsewhere : CodeFailure
    /** Rename, delete or removal from recents of a project a workspace has open. */
    data object InUse : CodeFailure
    data class Storage(val detail: String) : CodeFailure
    data class Clone(val failure: CodeCloneFailure) : CodeFailure
    /** A build machine whose host key isn't pinned yet, or differs from the pin (SSH, Tasks 6–7). */
    data object HostKeyUnknown : CodeFailure
    data object HostKeyChanged : CodeFailure
    /** The folder at a build machine's mirror place isn't this project's mirror from this device (sync, Task 8). */
    data object NotMirror : CodeFailure
    /** Open files with unsaved edits a git action would leave behind (engine code `dirty`): save them first. */
    data class Dirty(val paths: List<String>) : CodeFailure
    /** A git action the engine refused, or a git job's failure (Phase 4 Task 5): its stable code and detail. */
    data class Git(val error: CodeGitError) : CodeFailure
    /**
     * A folder on the way to the file (or the file itself) is a link now: nothing was written or read (engine code
     * `linkInPath`: save, open, create, rename, delete, replace-all, a folder's listing). A save keeps the text unsaved.
     */
    data object LinkInPath : CodeFailure

    companion object {
        /**
         * The failure a bridge refusal stands for, or the refusal itself when none fits (SE_PANIC, an unexpected
         * SE_INVALID, an SSH code): a thrown error either way, never a crash.
         */
        fun from(error: CodeNative.BridgeException): Exception {
            // The SSH and sync codes (hostKeyUnknown, hostKeyChanged, notMirror, notConfigured) are decoded only where SSH
            // and git answers are ([fromGit], [job], the build machines' own decoder): here they stay the refusal itself.
            val failure = when (error.status) {
                CodeNative.STALE -> Stale
                CodeNative.DISK_CHANGED -> DiskChanged
                CodeNative.HANDLE -> NotOpen
                CodeNative.LIMIT -> Limit
                CodeNative.IO -> Storage("io")
                // By the engine's stable code (senko_code.h), never its English text.
                CodeNative.INVALID -> when (error.code) {
                    "exists" -> NameTaken
                    "readOnly" -> ReadOnly
                    "binary" -> Binary
                    "badPath", "escapes" -> InvalidPath
                    "badName" -> InvalidName
                    "busy" -> Busy
                    "linkInPath" -> LinkInPath
                    else -> null
                }
                else -> null
            }
            return failure?.let(::CodeFailureException) ?: error
        }

        /** The failure a code stands for whatever status it came with: a call's or a job's result. Null for codes with no case. */
        fun code(code: String?): CodeFailure? = when (code) {
            "hostKeyUnknown" -> HostKeyUnknown
            "hostKeyChanged" -> HostKeyChanged
            "notMirror" -> NotMirror
            else -> null
        }

        /**
         * A refusal of a git action (SE_GIT_*, never any other action: the shared [from] keeps meaning what it always did,
         * so a buffer's SE_STALE "stale" stays [Stale]). The git codes ([CodeGitError.CODES]) with their detail, `dirty` as
         * [Dirty]; anything else as [from] maps it.
         */
        fun fromGit(error: CodeNative.BridgeException): Exception {
            code(error.code)?.let { return CodeFailureException(it) }
            git(error.code, CodeFailureDetail.parse(error.detailJson))?.let { return CodeFailureException(it) }
            return from(error)
        }

        /** The git failure a code stands for, with its detail; null for other codes. */
        fun git(code: String?, detail: CodeFailureDetail?): CodeFailure? {
            if (code == "dirty") return Dirty(detail?.paths.orEmpty())
            if (code == null || code !in CodeGitError.CODES) return null
            return Git(CodeGitError(code, detail?.paths.orEmpty(), detail?.kept.orEmpty(), detail?.pull ?: false))
        }

        /** A git job's failure (its last update's result): the code's own case, else the git failure, else a general one. */
        fun job(body: CodeJobFailureBody): CodeFailure {
            code(body.failure)?.let { return it }
            if (body.failure == "io") return Storage("io")
            return git(body.failure, body.detail) ?: Git(CodeGitError(body.failure))
        }
    }
}

open class CodeFailureException(val failure: CodeFailure) : Exception(failure.toString())

/**
 * A git job's host-key failure that carries what the person checks (the engine's detail): the Git tab asks with the shared
 * host-key sheet. Its [failure] is still [CodeFailure.HostKeyUnknown] / [CodeFailure.HostKeyChanged] for everyone else.
 */
class CodeHostKeyFailure(val question: com.usesenko.app.code.run.CodeHostKeyQuestion) : CodeFailureException(
    if (question is com.usesenko.app.code.run.CodeHostKeyQuestion.Unknown) CodeFailure.HostKeyUnknown else CodeFailure.HostKeyChanged)

/**
 * The `detail` of a refusal (senko_code.h): the paths it names, the files a pull's undo left as they were, and whether a
 * stopped checkout is a pull's. Other members are not read; a detail of another shape (an SSH host's) reads as empty.
 */
@Serializable
data class CodeFailureDetail(val paths: List<String>? = null, val kept: List<String>? = null, val pull: Boolean? = null) {
    companion object {
        fun parse(json: String?): CodeFailureDetail? = json?.let { text ->
            runCatching { codeJson.decodeFromString(serializer(), text) }.getOrNull()
        }

        fun of(element: JsonElement?): CodeFailureDetail? = element?.let { value ->
            runCatching { codeJson.decodeFromJsonElement(serializer(), value) }.getOrNull()
        }
    }
}

/**
 * A git job's failure result: `{"failure":code,"message":s,"detail":v}` (the message is never shown). [raw] is the detail
 * as it came (an SSH host's `host`/`port`/`fingerprint`… for the host-key codes).
 */
data class CodeJobFailureBody(val failure: String, val detail: CodeFailureDetail? = null,
                              val raw: kotlinx.serialization.json.JsonObject? = null) {
    companion object {
        /** The body of a job's result, or null when it isn't one. */
        fun parse(json: String?): CodeJobFailureBody? {
            val obj = json?.let { runCatching { codeJson.parseToJsonElement(it) as? kotlinx.serialization.json.JsonObject }.getOrNull() } ?: return null
            val failure = (obj["failure"] as? JsonPrimitive)?.takeIf { it.isString }?.content ?: return null
            return CodeJobFailureBody(failure, CodeFailureDetail.of(obj["detail"]), obj["detail"] as? kotlinx.serialization.json.JsonObject)
        }
    }
}

/**
 * A git refusal by its stable code (the engine's, or `noJob` for a job the engine forgot), with the paths its detail
 * names. Shown through CodeGitMessages, never with the engine's text. iOS twin: CodeGitError in CodeTypes.swift.
 */
data class CodeGitError(val code: String, val paths: List<String> = emptyList(), val kept: List<String> = emptyList(), val pull: Boolean = false) {
    companion object {
        /** The codes git actions and jobs answer that keep a git meaning (`dirty` is [CodeFailure.Dirty]). */
        val CODES: Set<String> = setOf(
            "notRepo", "unsafeRepo", "conflict", "staleHunk", "nothingToCommit", "checkoutIncomplete", "markersRemain",
            "notMerging", "merging", "badRemote", "notConfigured", "cancelled", "auth", "network", "tls", "notFound", "rejected",
            "stale", "tooLarge", "unsupportedUrl", "noJob", "badRequest", "invalid", "outsideMerge",
        )
    }
}

/** The bridge's failure body, `{"code","message"}`, as a [CodeNative.BridgeException] (CodeNative.run's). */
object CodeFailures {
    @Serializable
    private data class Body(val code: String? = null, val message: String? = null, val detail: JsonElement? = null)

    @JvmStatic
    fun bridgeFailure(status: Int, bytes: ByteArray?, revision: Long): CodeNative.BridgeException {
        val body = bytes?.takeIf { it.isNotEmpty() }?.let { raw ->
            runCatching { codeJson.decodeFromString(Body.serializer(), String(raw, Charsets.UTF_8)) }.getOrNull()
                // A detail this build can't read never loses the code.
                ?: runCatching { codeJson.decodeFromString(Body.serializer(), String(raw, Charsets.UTF_8).let(::withoutDetail)) }.getOrNull()
        }
        return CodeNative.BridgeException(status, body?.code, body?.message.orEmpty(), revision,
            body?.detail?.takeIf { it !is kotlinx.serialization.json.JsonNull }?.toString())
    }

    private fun withoutDetail(text: String): String =
        (runCatching { codeJson.parseToJsonElement(text) as? kotlinx.serialization.json.JsonObject }.getOrNull()
            ?.let { kotlinx.serialization.json.JsonObject(it - "detail") }?.toString()) ?: text
}

internal fun codeFail(failure: CodeFailure): Nothing = throw CodeFailureException(failure)
