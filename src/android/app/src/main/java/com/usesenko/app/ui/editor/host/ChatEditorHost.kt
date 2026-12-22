package com.usesenko.app.ui.editor.host

import android.content.Context
import androidx.annotation.MainThread
import androidx.compose.runtime.Composable
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.sandbox.ShellScope
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext
import org.json.JSONObject

/** A document an editor chat belongs to. Identity is kind + id; the name is display-only. */
class DocumentRef(val kind: String, val id: String, val name: String) {
    fun sameDocument(other: DocumentRef): Boolean = kind == other.kind && id == other.id

    override fun equals(other: Any?): Boolean = other is DocumentRef && sameDocument(other)
    override fun hashCode(): Int = 31 * kind.hashCode() + id.hashCode()
    override fun toString(): String = "DocumentRef($kind, $id, $name)"

    /** `{"kind":…,"id":…,"name":…}`, keys in that order, byte-identical to iOS. */
    fun toJson(): String = "${identityPrefix(kind, id)}\"name\":${quote(name)}}"

    companion object {
        /**
         * `{"kind":…,"id":…,` — the start of [toJson] for this kind and id, with
         * the same escaping. Every stored ref with this identity starts with it,
         * whatever its name, so a query can match on the prefix.
         */
        fun identityPrefix(kind: String, id: String): String = "{\"kind\":${quote(kind)},\"id\":${quote(id)},"

        fun fromJson(json: String): DocumentRef? = runCatching {
            val obj = JSONObject(json)
            if (!obj.has("kind") || !obj.has("id") || !obj.has("name")) return null
            val kind = obj.get("kind") as? String ?: return null
            val id = obj.get("id") as? String ?: return null
            val name = obj.get("name") as? String ?: return null
            DocumentRef(kind, id, name)
        }.getOrNull()

        private fun quote(s: String): String {
            val out = StringBuilder("\"")
            for (c in s) when {
                c == '"' -> out.append("\\\"")
                c == '\\' -> out.append("\\\\")
                c == '\n' -> out.append("\\n")
                c == '\r' -> out.append("\\r")
                c == '\t' -> out.append("\\t")
                c.code < 0x20 -> out.append("\\u%04x".format(c.code))
                else -> out.append(c)
            }
            return out.append('"').toString()
        }
    }
}

/** How an editor message's run ended. */
enum class EditorMessageOutcome { COMPLETED, STOPPED, FAILED, LIMIT }

data class EditorHostToolResult(
    val text: String,
    val success: Boolean,
    val imagePng: ByteArray? = null,
    /** What [imagePng] really holds: PNG unless the host says otherwise (Photos' look is a JPEG). */
    val imageMime: String = "image/png",
)

/** Added to a result whose picture the chat's model can't take, so it works from the text and never guesses. */
const val EDITOR_UNSEEN_NOTE = "You can't see this picture: the chosen model doesn't take pictures." // l10n-ok: said to the model

/**
 * An open editor the chat engine drives: its tools, prompt text, per-message context note and tool execution.
 *
 * The functions are called on the main thread, like iOS's @MainActor host. The
 * properties are read from any thread (the agent loop builds requests off the
 * main thread), so they must be immutable or thread-safe.
 */
interface ChatEditorHost {
    /** Immutable; read from any thread. */
    val documentRef: DocumentRef
    /** Immutable or thread-safe; read from any thread when each request is built. */
    val tools: List<AgentToolDefinition>
    /** Immutable or thread-safe; read from any thread when the system prompt is built. */
    val promptSection: String
    /** Called on the main thread, like iOS's @MainActor host. */
    @MainThread suspend fun contextNote(): String
    /** Called on the main thread, like iOS's @MainActor host. */
    @MainThread suspend fun handle(name: String, argumentsJson: String): EditorHostToolResult
    /** Called before the first host tool call of a user message. Called on the main thread, like iOS's @MainActor host. */
    @MainThread fun beginMessage()
    /** Called once when that message's run ends, even when the run was cancelled. Called on the main thread, like iOS's @MainActor host. */
    @MainThread fun endMessage(outcome: EditorMessageOutcome)

    /**
     * Built-in tools whose calls go to [handle] and whose definitions [tools] replace (same name, in the built-in's
     * place). Only `file_read`, `file_write` and `file_edit` can be replaced; any other name is logged and ignored. Fixed
     * when the host is made (read from any thread). Default: none.
     */
    val replacesBuiltInTools: Set<String> get() = emptySet()

    /**
     * The host's hold on `shell_execute`: where this conversation's commands run and what it says first. Fixed when the
     * host is made (read from any thread). Default null: the chat's own shell, as before.
     */
    val shellPolicy: EditorShellPolicy? get() = null

    /** The chat let go of this host (the panel closed, the app went to the background), whether or not a run was going. Main thread. */
    @MainThread fun chatDetached() {}
}

/**
 * How a host holds `shell_execute` ([ChatEditorHost.shellPolicy]). [scope] is where its commands run; null: this
 * conversation has no shell (nothing runs). [preflight] runs on the main thread after the host's message opened, before
 * the command: a non-null answer is the tool's output and nothing runs. [finished] runs after a command that ran
 * (command, tool-use id, exit code or null, output). iOS twin: EditorShellPolicy in ChatEditorHost.swift.
 */
class EditorShellPolicy(
    val scope: ShellScope?,
    val preflight: suspend (command: String, toolUseId: String) -> String?,
    val finished: suspend (command: String, toolUseId: String, exitCode: Int?, output: String) -> Unit,
)

/**
 * The tool call an editor host is handling, in the coroutine context around [ChatEditorHost.handle] and a shell policy's
 * steps, so a host can bind what it shows (an approval) to the tool row. iOS twin: EditorToolCall.id (a task local).
 */
class EditorToolCall(val id: String) : AbstractCoroutineContextElement(Key) {
    companion object Key : CoroutineContext.Key<EditorToolCall>
}

/**
 * A host that draws some of its tool rows itself (Code's diff, command and approval cards). The chat's tool rows ask it
 * before drawing today's pill; false, or no host attached, keeps today's pill. A host builds a card only from its own
 * record of what ran, never from the model's text. Provider tool-use ids can repeat across turns (some servers number
 * every reply's calls from `call_0`), so a row is named by its id, its tool name and [rank]: how many later rows of the
 * conversation carry the same id and name (0 for the newest; [EditorToolCardRank]). The host keys its records per call
 * and answers the call at that rank. No other editor implements it, so their rows are unchanged. iOS twin:
 * EditorToolCards in ChatEditorHost.swift.
 */
interface EditorToolCards {
    /** Draws the card of the row [toolUseId] of tool [name] at [rank]; true when it drew one. */
    @Composable
    fun Card(toolUseId: String, name: String, rank: Int): Boolean

    /**
     * Bumped when the host wants the transcript at its newest row (Code's banner Review: the waiting approval's card is
     * there). Read in composition (Compose state). Default: never.
     */
    val scrollToLatestRequests: Int get() = 0

    /**
     * True while the chat's floating "running" tool bar must not show (Code: a tool call waits for the person's approval;
     * nothing runs, and its card is the one place the command is shown). Read in composition. Default: never.
     */
    @Composable
    fun hidesRunningBar(): Boolean = false
}

/** A row's rank among the conversation's rows with the same tool-use id and tool name (iOS EditorToolCardLookup.rank). */
object EditorToolCardRank {
    /** One tool row: the message it is in, its tool-use id and its tool name. */
    data class Row(val messageId: String, val toolUseId: String, val name: String)

    /** How many rows after [row] in [rows] (oldest first) carry its id and name; 0 when it is the newest, or isn't in [rows]. */
    fun of(row: Row, rows: List<Row>): Int {
        var seen = false
        var later = 0
        for (other in rows) {
            if (other.toolUseId != row.toolUseId || other.name != row.name) continue
            if (!seen && other.messageId == row.messageId) seen = true else if (seen) later += 1
        }
        return if (seen) later else 0
    }
}

/** Lets a chat reopen its document and still list its tools when the editor isn't open. */
object EditorDocumentCatalog {
    private class Entry(
        val stubTools: List<AgentToolDefinition>,
        val stubText: String?,
        val ownsShell: Boolean,
        val open: (Context, DocumentRef) -> Boolean,
    )
    private val entries = HashMap<String, Entry>()

    /**
     * Kinds whose chats own their shell whether or not they are registered: a Code conversation (kind `code`) keeps no
     * chat shell even in a build where Code isn't registered (its feature flag off), since its history may hold project
     * content and commands.
     */
    private val alwaysOwnShell = setOf("code")

    /**
     * [stubText] is what a stub tool call answers while the editor is closed (null: the chat's generic "isn't open").
     * [ownsShell]: the kind's chats run commands only in the shell their open editor gives them (Code); with no editor
     * attached they have none, and never the chat's own.
     */
    @Synchronized
    fun register(
        kind: String,
        stubTools: List<AgentToolDefinition>,
        stubText: String? = null,
        ownsShell: Boolean = false,
        open: (Context, DocumentRef) -> Boolean,
    ) {
        entries[kind] = Entry(stubTools, stubText, ownsShell, open)
    }

    /** Whether chats of [kind] own their shell (see [register]); `code` always does. */
    @Synchronized
    fun ownsShell(kind: String): Boolean = kind in alwaysOwnShell || entries[kind]?.ownsShell == true

    @Synchronized
    fun stubTools(kind: String): List<AgentToolDefinition> = entries[kind]?.stubTools.orEmpty()

    /** The registered stub answer for the editor tool [name], if its kind has one (iOS: stubText(forTool:)). */
    @Synchronized
    fun stubText(name: String): String? = entries.values.firstOrNull { e -> e.stubTools.any { it.name == name } }?.stubText

    /** The registered stub answer for [kind], if it has one (iOS: stubText(forKind:)). */
    @Synchronized
    fun stubTextForKind(kind: String): String? = entries[kind]?.stubText

    /** Forgets every registration. For tests. */
    @Synchronized
    fun reset() = entries.clear()

    /** False when no resolver is registered for the kind or the document is gone. */
    fun open(context: Context?, ref: DocumentRef): Boolean {
        val entry = synchronized(this) { entries[ref.kind] } ?: return false
        return context != null && entry.open(context, ref)
    }
}
