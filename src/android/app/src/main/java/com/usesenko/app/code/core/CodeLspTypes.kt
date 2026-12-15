package com.usesenko.app.code.core

import com.usesenko.app.code.run.CodeHostKeyQuestion
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull

// The engine's language-server and no-server shapes (senko_code.h, "Language servers (SE_LSP_*)" and "No language
// server"), as the host reads them. Phase 5 runs every server on one of the person's build machines; the device has the
// engine's word completion and outline. Only the named fields are read: a result object is never kept or forwarded as it
// is. iOS twin: Code/Core/CodeLspTypes.swift.

internal fun JsonElement?.str(): String? = (this as? JsonPrimitive)?.takeIf { it.isString }?.content
private fun JsonElement?.long(): Long? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull
private fun JsonElement?.int(): Int? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
private fun JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull
private fun parse(bytes: ByteArray): JsonElement? = runCatching { codeJson.parseToJsonElement(String(bytes, Charsets.UTF_8)) }.getOrNull()

/** A catalogue row (`SE_LSP_SERVERS`): one server, the languages it serves, and the project's clients of it. */
data class CodeLspServerRow(
    val server: String,
    /** The server's own product name (not translated; never names an operating system). */
    val displayName: String,
    val languages: List<String>,
    /** Root markers present at the project's top (plain file names). */
    val found: List<String> = emptyList(),
    val clients: List<Client> = emptyList(),
) {
    data class Client(val client: Long, val state: CodeLspState)

    companion object {
        /** The rows of an answer; a row that doesn't read is left out (`found`/`clients` default to empty). */
        fun list(bytes: ByteArray): List<CodeLspServerRow> {
            val rows = parse(bytes) as? JsonArray ?: throw CodeNative.BridgeException(CodeNative.PANIC, "unreadable answer", 0)
            return rows.mapNotNull { row ->
                val obj = row as? JsonObject ?: return@mapNotNull null
                val server = obj["server"].str() ?: return@mapNotNull null
                val name = obj["displayName"].str() ?: return@mapNotNull null
                val languages = (obj["languages"] as? JsonArray)?.mapNotNull { it.str() } ?: return@mapNotNull null
                val found = (obj["found"] as? JsonArray)?.mapNotNull { it.str() }.orEmpty()
                val clients = (obj["clients"] as? JsonArray)?.mapNotNull { c ->
                    val o = c as? JsonObject ?: return@mapNotNull null
                    val id = o["client"].long() ?: return@mapNotNull null
                    Client(id, CodeLspState.of(o["state"] as? JsonObject ?: return@mapNotNull null))
                }.orEmpty()
                CodeLspServerRow(server, name, languages, found, clients)
            }
        }
    }
}

/**
 * A client's state (`SE_LSP_WAIT`'s `state` events, `SE_LSP_SERVERS`). Text in [Indexing] is the server's: untrusted,
 * shown plain with hidden characters visible, never logged.
 */
sealed interface CodeLspState {
    data object Starting : CodeLspState
    data object Ready : CodeLspState
    data class Indexing(val title: String, val percent: Int?) : CodeLspState {
        override fun toString(): String = "Indexing($percent)"
    }
    data class Restarting(val attempt: Int) : CodeLspState
    data class Stopped(val stop: CodeLspStop) : CodeLspState

    val isRunning: Boolean get() = this !is Stopped

    companion object {
        fun of(obj: JsonObject): CodeLspState = when (obj["state"].str()) {
            "starting" -> Starting
            "ready" -> Ready
            "indexing" -> Indexing(obj["title"].str() ?: "",
                (obj["percent"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull?.let { it.coerceIn(0.0, 100.0).toInt() })
            "restarting" -> Restarting(obj["attempt"].int() ?: 1)
            "stopped" -> Stopped((obj["reason"] as? JsonObject)?.let(CodeLspStop::of) ?: CodeLspStop("crashed"))
            else -> Stopped(CodeLspStop("crashed"))
        }
    }
}

/**
 * Why a client stopped. [code] is `machineUnreachable`'s detail code ("network", "hostKeyChanged", "badPath", "limit" for
 * "limit: …"); the English text `protocol` and `initializeFailed` carry is not kept (never shown, never logged).
 */
data class CodeLspStop(val kind: String, val code: String? = null) {
    companion object {
        fun of(obj: JsonObject): CodeLspStop {
            val kind = obj["kind"].str() ?: "crashed"
            val code = if (kind == "machineUnreachable") obj["detail"].str()?.substringBefore(':') else null
            return CodeLspStop(kind, code)
        }
    }
}

/** One `SE_LSP_WAIT` event. A result's payload is the server's answer as the engine shaped it: its request reads it. */
sealed interface CodeLspEvent {
    data class State(val client: Long, val server: String, val machine: String?, val state: CodeLspState) : CodeLspEvent
    /**
     * [source]: `publish` (a server published for the path since the last wait), `cleared` (a client stopped or restarted
     * and its list went) or `edit` (only the engine moved, marked stale or clamped its stored list; no server involved);
     * an event without one (an older engine) reads as `edit`. [version]: with `publish` only, the buffer revision the
     * latest publish was for (null: a file not open in the engine, or the server sent none).
     */
    data class Diagnostics(val path: String, val errors: Int, val warnings: Int, val source: String = EDIT, val version: Long? = null) : CodeLspEvent {
        override fun toString(): String = "Diagnostics($errors, $warnings, $source, $version)"

        companion object {
            const val PUBLISH = "publish"
            const val CLEARED = "cleared"
            const val EDIT = "edit"
        }
    }
    data class Result(val client: Long, val ticket: Long, val revision: Long, val stale: Boolean, val result: JsonElement = JsonNull) : CodeLspEvent {
        override fun toString(): String = "Result($ticket, $revision, $stale)"
    }
    data class Failed(val ticket: Long) : CodeLspEvent
    data object Other : CodeLspEvent

    companion object {
        /** One event, or null when it doesn't read (skipped, never the whole answer). */
        fun of(element: JsonElement): CodeLspEvent? {
            val obj = element as? JsonObject ?: return null
            return when (obj["type"].str()) {
                "state" -> State(obj["client"].long() ?: return null, obj["server"].str() ?: return null,
                    ((obj["host"] as? JsonObject)?.get("machine") as? JsonObject)?.get("id").str(),
                    CodeLspState.of(obj["state"] as? JsonObject ?: return null))
                "diagnostics" -> Diagnostics(obj["path"].str() ?: return null, obj["errors"].int() ?: return null, obj["warnings"].int() ?: return null,
                    obj["source"].str()?.takeIf { it == Diagnostics.PUBLISH || it == Diagnostics.CLEARED } ?: Diagnostics.EDIT,
                    (obj["version"] as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull)
                "result" -> Result(obj["client"].long() ?: return null, obj["ticket"].long() ?: return null, obj["revision"].long() ?: return null,
                    obj["stale"].bool() ?: false, obj["result"] ?: JsonNull)
                "failed" -> Failed(obj["ticket"].long() ?: return null)
                null -> null
                else -> Other
            }
        }
    }
}

/** `SE_LSP_WAIT`'s answer; an event that doesn't read is skipped. Null when the answer itself doesn't read. */
data class CodeLspWaitAnswer(val events: List<CodeLspEvent>, val more: Boolean) {
    companion object {
        fun of(bytes: ByteArray): CodeLspWaitAnswer? {
            val obj = parse(bytes) as? JsonObject ?: return null
            val events = obj["events"] as? JsonArray ?: return null
            return CodeLspWaitAnswer(events.mapNotNull(CodeLspEvent::of), obj["more"].bool() ?: false)
        }
    }
}

/**
 * What `SE_LSP_PLAN` answered: how the server would start on the machine, for the person's start card and server sheet
 * ONLY. It holds the machine's address, the mirror's path, the program's path, the whole command line and the person's
 * full machine `PATH`: it is never given to Senko, the model or a tool result, never logged, never in a crash report and
 * never in saved instance state. [toString] shows nothing of it. [raw] is the engine's object exactly as answered:
 * `SE_LSP_START` gets it back unchanged (the plan the card showed is the plan that runs).
 */
class CodeLspPlan(
    val server: String,
    val displayName: String,
    val machineId: String,
    val machineName: String,
    /** `user@host:port`. */
    val destination: String,
    /** The mirror folder on the machine. */
    val mirror: String,
    /** The server program the machine's login shell found. */
    val program: String,
    /** The exact line the machine's login shell is given (it holds the full `PATH` too). */
    val command: String,
    /** The machine's login `PATH` as the server sees it: shown only on the person's request. */
    val searchPath: String,
    /** The plan object as the engine answered it. */
    val raw: JsonObject,
) {
    override fun toString(): String = "CodeLspPlan(redacted)"
    override fun equals(other: Any?): Boolean = other is CodeLspPlan && other.raw == raw
    override fun hashCode(): Int = raw.hashCode()

    /** `SE_LSP_PLAN`'s answer: the plan (typed, and raw for the start), its facts and the restart limit. */
    class Answer(val plan: CodeLspPlan, val facts: List<String>, val restartLimit: Int) {
        override fun toString(): String = "CodeLspPlan.Answer(redacted)"
    }

    companion object {
        fun answer(bytes: ByteArray): Answer {
            fun unreadable(): Nothing = throw CodeNative.BridgeException(CodeNative.PANIC, "unreadable answer", 0)
            val root = parse(bytes) as? JsonObject ?: unreadable()
            val obj = root["plan"] as? JsonObject ?: unreadable()
            fun text(key: String) = obj[key].str() ?: unreadable()
            val plan = CodeLspPlan(text("server"), text("displayName"), text("machineId"), text("machineName"), text("destination"),
                text("mirror"), text("program"), text("command"), text("searchPath"), obj)
            val facts = (root["facts"] as? JsonArray)?.mapNotNull { it.str() }.orEmpty()
            return Answer(plan, facts, root["restartLimit"].int() ?: 3)
        }
    }
}

/** `SE_WORD_COMPLETE`'s answer: words for the identifier before the caret, from open buffers only. */
data class CodeWordCompletion(val prefix: String, val start: CodePos, val end: CodePos, val items: List<String>, val incomplete: Boolean) {
    override fun toString(): String = "CodeWordCompletion(${items.size})"

    companion object {
        fun of(bytes: ByteArray): CodeWordCompletion? {
            val obj = parse(bytes) as? JsonObject ?: return null
            val range = obj["range"] as? JsonObject ?: return null
            fun pos(element: JsonElement?): CodePos? {
                val p = element as? JsonObject ?: return null
                return CodePos(p["line"].int() ?: return null, p["col"].int() ?: return null)
            }
            val items = (obj["items"] as? JsonArray)?.mapNotNull { (it as? JsonObject)?.get("label").str() } ?: return null
            return CodeWordCompletion(obj["prefix"].str() ?: return null, pos(range["start"]) ?: return null, pos(range["end"]) ?: return null,
                items, obj["incomplete"].bool() ?: false)
        }
    }
}

/** `SE_OUTLINE`'s answer (and the shape of a server's document symbols): the buffer's definitions, nested. */
data class CodeOutline(val available: Boolean, val symbols: List<CodeOutlineSymbol>, val truncated: Boolean) {
    companion object {
        fun of(bytes: ByteArray): CodeOutline? {
            val obj = parse(bytes) as? JsonObject ?: return null
            return CodeOutline(obj["available"].bool() ?: return null,
                (obj["symbols"] as? JsonArray)?.mapNotNull(CodeOutlineSymbol::of).orEmpty(), obj["truncated"].bool() ?: false)
        }
    }
}

/** One definition: [name] is the file's own text (plain, shown with hidden characters visible). Points are UTF-16. */
data class CodeOutlineSymbol(
    val name: String,
    val kind: Int,
    val range: Pair<CodePos, CodePos>,
    val selectionRange: Pair<CodePos, CodePos>,
    val children: List<CodeOutlineSymbol> = emptyList(),
) {
    override fun toString(): String = "CodeOutlineSymbol($kind)"

    companion object {
        fun of(element: JsonElement): CodeOutlineSymbol? {
            val obj = element as? JsonObject ?: return null
            fun point(e: JsonElement?): CodePos? {
                val p = e as? JsonObject ?: return null
                return CodePos(p["line"].int() ?: return null, p["character"].int() ?: return null)
            }
            fun range(e: JsonElement?): Pair<CodePos, CodePos>? {
                val r = e as? JsonObject ?: return null
                return (point(r["start"]) ?: return null) to (point(r["end"]) ?: return null)
            }
            return CodeOutlineSymbol(obj["name"].str() ?: return null, obj["kind"].int() ?: 13, range(obj["range"]) ?: return null,
                range(obj["selectionRange"]) ?: return null, (obj["children"] as? JsonArray)?.mapNotNull(::of).orEmpty())
        }

        /** The symbols and their children, depth first, with their depth (the outline's rows). */
        fun flatten(symbols: List<CodeOutlineSymbol>, depth: Int = 0): List<Pair<CodeOutlineSymbol, Int>> =
            symbols.flatMap { listOf(it to depth) + flatten(it.children, depth + 1) }
    }
}

/**
 * Why a start (or its plan, or a sync and restart) was refused, by the engine's stable code (never its message). The
 * host's own reason ([MachineChanged]) is a case too. Shown through CodeServerMessages.
 */
sealed interface CodeServerRefusal {
    /** No usable server program on the machine. */
    data object NoServer : CodeServerRefusal
    /** The machine's login `PATH` has an entry that would find programs in the project ([pathEntry]), or the mirror's path can't be named (null). */
    data class BadPath(val pathEntry: String?) : CodeServerRefusal
    data class HostKeyUnknown(val question: CodeHostKeyQuestion?) : CodeServerRefusal
    data class HostKeyChanged(val question: CodeHostKeyQuestion?) : CodeServerRefusal
    /** Another start of the project is under way (nothing ran). */
    data object Starting : CodeServerRefusal
    /** A sync of the project to that machine is under way. */
    data object Busy : CodeServerRefusal
    data object Limit : CodeServerRefusal
    data object NotConfigured : CodeServerRefusal
    data object Network : CodeServerRefusal
    data object Auth : CodeServerRefusal
    data object NotMirror : CodeServerRefusal
    data class Conflict(val paths: List<String>) : CodeServerRefusal
    /** The machine refused the command. */
    data object Invalid : CodeServerRefusal
    /** The build machine was edited or removed since the card was made. */
    data object MachineChanged : CodeServerRefusal
    data object Other : CodeServerRefusal

    /** The refusal's code, as tests and the card's test tag name it. */
    val code: String
        get() = when (this) {
            NoServer -> "noServer"
            is BadPath -> "badPath"
            is HostKeyUnknown -> "hostKeyUnknown"
            is HostKeyChanged -> "hostKeyChanged"
            Starting -> "starting"
            Busy -> "busy"
            Limit -> "limit"
            NotConfigured -> "notConfigured"
            Network -> "network"
            Auth -> "auth"
            NotMirror -> "notMirror"
            is Conflict -> "conflict"
            Invalid -> "invalid"
            MachineChanged -> "machineChanged"
            Other -> "other"
        }

    companion object {
        fun of(error: CodeNative.BridgeException): CodeServerRefusal {
            val detail = error.detailJson?.let { runCatching { codeJson.parseToJsonElement(it) as? JsonObject }.getOrNull() }
            return when (error.code) {
                "noServer" -> NoServer
                "badPath" -> BadPath(detail?.get("pathEntry").str())
                "hostKeyUnknown" -> HostKeyUnknown(CodeHostKeyQuestion.of(error.code, detail))
                "hostKeyChanged" -> HostKeyChanged(CodeHostKeyQuestion.of(error.code, detail))
                "starting" -> Starting
                "busy" -> Busy
                "limit" -> Limit
                "notConfigured" -> NotConfigured
                "network" -> Network
                "auth" -> Auth
                "notMirror" -> NotMirror
                "conflict" -> Conflict((detail?.get("paths") as? JsonArray)?.mapNotNull { it.str() }.orEmpty())
                "invalid" -> Invalid
                else -> if (error.status == CodeNative.LIMIT) Limit else Other
            }
        }
    }
}
