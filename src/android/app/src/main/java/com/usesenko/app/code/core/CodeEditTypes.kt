package com.usesenko.app.code.core

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull

// A language server's edits as the person reviews and applies them (Phase 5 Tasks 8c and 9c): the engine holds the edit
// behind a handle, shows it whole through SE_LSP_PREVIEW_EDIT and applies exactly that preview, by its handle, through
// SE_LSP_APPLY. Every text in a preview (old and new text, paths) is untrusted: shown exactly, hidden characters visible,
// never cut by the UI, never logged (no toString prints it), never handed to Senko. iOS twin: Code/Core/CodeEditTypes.swift.

private fun JsonElement?.int(): Int? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.intOrNull
private fun JsonElement?.long(): Long? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.longOrNull
private fun JsonElement?.bool(): Boolean? = (this as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull

private fun pos(element: JsonElement?): CodePos? {
    val obj = element as? JsonObject ?: return null
    return CodePos(obj["line"].int()?.takeIf { it >= 0 } ?: return null, obj["col"].int()?.takeIf { it >= 0 } ?: return null)
}

/** A rename's, a code action's or a format's answer: an edit the engine keeps (preview it by its handle), or not offered. */
sealed interface CodeHeldEdit {
    class Edit(val handle: String) : CodeHeldEdit {
        override fun toString(): String = "Edit(redacted)"
    }
    /** Not offered, nothing kept: "outsideProject", "protectedPath", "deletesFiles", "badEdit", "tooLarge". */
    data class Unavailable(val code: String) : CodeHeldEdit

    companion object {
        fun of(element: JsonElement?): CodeHeldEdit? {
            val obj = element as? JsonObject ?: return null
            obj["edit"].str()?.takeIf { it.isNotEmpty() }?.let { return Edit(it) }
            return obj["unavailable"].str()?.let { Unavailable(it) }
        }
    }
}

/** `prepareRename`: null (nothing to rename here) | `{"range","placeholder"?}` | `{"defaultBehavior"}`. */
sealed interface CodePrepareRename {
    data object Empty : CodePrepareRename
    class Range(val range: CodeLspRange, val placeholder: String?) : CodePrepareRename {
        override fun toString(): String = "Range(redacted)"
    }
    data object DefaultBehavior : CodePrepareRename

    companion object {
        fun of(element: JsonElement?): CodePrepareRename? = when (element) {
            null, is JsonNull -> Empty
            is JsonObject -> CodeLspRange.of(element["range"])?.let { Range(it, element["placeholder"].str()) }
                ?: if (element.containsKey("defaultBehavior")) DefaultBehavior else null
            else -> null
        }
    }
}

/**
 * SE_LSP_PREVIEW_EDIT's answer: every file with its counts and every listed change whole; [unlisted] changes past the
 * listing caps (2,000 changes / 4 MiB) are never applied (SE_LSP_APPLY refuses `previewTruncated`).
 */
class CodeEditPreview(
    /** The handle SE_LSP_APPLY takes (used up by the apply). */
    val preview: String,
    val files: List<File>,
    val fileCount: Int = files.size,
    val editCount: Int = files.sumOf { it.edits },
    val truncated: Boolean = false,
    val unlisted: Int = 0,
) {
    class Change(val start: CodePos, val end: CodePos, val old: String, val new: String) {
        override fun toString(): String = "Change(redacted)"
    }

    enum class Op(val raw: String) { EDIT("edit"), CREATE("create"), RENAME("rename") }

    class File(
        /** The name before the edit. */
        val path: String,
        val op: Op = Op.EDIT,
        /** A rename's new name. */
        val newPath: String? = null,
        /** Applied to the open buffer (unsaved, one undo step), else written to the file. */
        val open: Boolean = false,
        val edits: Int = 0,
        /** More edits than listed. */
        val more: Boolean = false,
        val changes: List<Change> = emptyList(),
    ) {
        override fun toString(): String = "File(${op.raw}, $edits)"
    }

    /** Everything was listed (nothing the person can't see would be applied). */
    val listedWhole: Boolean get() = unlisted == 0 && !truncated && files.none { it.more }

    /** The one file a format touches: exactly [path], edited in place, no create, no rename, everything listed. */
    fun isOnlyEdits(path: String): Boolean =
        listedWhole && files.size == 1 && fileCount == 1 && files[0].op == Op.EDIT && files[0].path == path && files[0].newPath == null

    override fun toString(): String = "CodeEditPreview($fileCount, $editCount, $unlisted)"

    companion object {
        /** A preview that doesn't read is refused whole (never half shown): null. */
        fun of(bytes: ByteArray): CodeEditPreview? {
            val obj = runCatching { codeJson.parseToJsonElement(String(bytes, Charsets.UTF_8)) }.getOrNull() as? JsonObject ?: return null
            val handle = obj["preview"].str() ?: return null
            val files = (obj["files"] as? JsonArray ?: return null).map { raw ->
                val f = raw as? JsonObject ?: return null
                val op = Op.entries.firstOrNull { it.raw == f["op"].str() } ?: return null
                val changes = (f["changes"] as? JsonArray)?.map { c ->
                    val change = c as? JsonObject ?: return null
                    Change(pos(change["start"]) ?: return null, pos(change["end"]) ?: return null, change["old"].str() ?: return null,
                        change["new"].str() ?: return null)
                }.orEmpty()
                File(f["path"].str() ?: return null, op, f["newPath"].str(), f["open"].bool() ?: false, f["edits"].int() ?: return null,
                    f["more"].bool() ?: false, changes)
            }
            return CodeEditPreview(handle, files, obj["fileCount"].int() ?: return null, obj["editCount"].int() ?: return null,
                obj["truncated"].bool() ?: false, maxOf(0, obj["unlisted"].int() ?: 0))
        }
    }
}

/** SE_LSP_APPLY's answer: each file (by its name after a rename), an open buffer's new revision (0: written on disk), the buffer id. */
class CodeApplyAnswer(val files: List<File>) {
    class File(val path: String, val revision: Long, val buffer: Long?) {
        override fun toString(): String = "File($revision)"
    }

    override fun toString(): String = "CodeApplyAnswer(${files.size})"

    companion object {
        fun of(bytes: ByteArray): CodeApplyAnswer? {
            val obj = runCatching { codeJson.parseToJsonElement(String(bytes, Charsets.UTF_8)) }.getOrNull() as? JsonObject ?: return null
            return CodeApplyAnswer((obj["files"] as? JsonArray ?: return null).map { raw ->
                val f = raw as? JsonObject ?: return null
                File(f["path"].str() ?: return null, f["revision"].long() ?: 0, f["buffer"].long())
            })
        }
    }
}

/**
 * Why a server's edit was not offered, not previewed or not applied: the engine's code (never its message) with the paths
 * it names. `applyIncomplete` is the one case where something changed: the paths left changed. Said plainly by
 * `CodeEditMessages` (ui).
 */
data class CodeEditRefusal(val code: String, val paths: List<String> = emptyList(), val unlisted: Int = 0) {
    override fun toString(): String = "CodeEditRefusal($code, ${paths.size})"

    companion object {
        /** The project closed meanwhile: nothing to say. */
        val CLOSED = CodeEditRefusal("closed")

        fun of(error: Throwable?): CodeEditRefusal {
            val bridge = error as? CodeNative.BridgeException ?: return CodeEditRefusal("failed")
            if (bridge.status == CodeNative.HANDLE || bridge.code == "cancelled") return CLOSED
            val code = bridge.code?.takeIf { it.isNotEmpty() } ?: if (bridge.status == CodeNative.STALE) "stale" else "failed"
            val detail = runCatching { codeJson.parseToJsonElement(bridge.detailJson ?: "null") as? JsonObject }.getOrNull()
            val paths = (detail?.get("paths") as? JsonArray)?.mapNotNull { it.str() }.orEmpty()
            return CodeEditRefusal(code, paths, maxOf(0, detail?.get("unlisted").int() ?: 0))
        }

        /** Refusals that can go away when asked again (another revision, a moment later, a new preview). */
        fun retries(code: String): Boolean = code in setOf("stale", "busy", "badRequest", "exists", "linkInPath", "failed", "io", "internal")
    }
}

/**
 * One code action as the engine shaped it: the server's title (plain), its kind, and what it can do here: an edit to
 * preview ([edit]), an action the server resolves first ([action]), or nothing Code runs: a [disabled] reason (the
 * server's text) or [unavailable] (Senko's code: `runsCommand` for an action that only runs a server command, which Code
 * never does; `noEdit`; Held's codes). No command, argument or data crosses.
 */
class CodeCodeAction(
    val title: String,
    val kind: String? = null,
    val isPreferred: Boolean = false,
    val disabled: String? = null,
    val edit: String? = null,
    val unavailable: String? = null,
    val commandSkipped: Boolean = false,
    val action: String? = null,
) {
    /** The person can choose it: an edit to preview, or an action to resolve; never a disabled one, never a command. */
    val choosable: Boolean get() = disabled == null && unavailable == null && (edit != null || action != null)

    override fun toString(): String = "CodeCodeAction($choosable, $unavailable)"

    companion object {
        fun of(element: JsonElement?): CodeCodeAction? {
            val obj = element as? JsonObject ?: return null
            return CodeCodeAction(obj["title"].str() ?: return null, obj["kind"].str(), obj["isPreferred"].bool() ?: false,
                obj["disabled"].str(), obj["edit"].str(), obj["unavailable"].str(), obj["commandSkipped"].bool() ?: false, obj["action"].str())
        }

        /** An answer's list (null answer: empty): actions that don't read are dropped. Null when it isn't a list. */
        fun list(element: JsonElement?): List<CodeCodeAction>? = when (element) {
            null, is JsonNull -> emptyList()
            is JsonArray -> element.mapNotNull(::of)
            else -> null
        }

        /** Choosable first: preferred, then quick fixes, then the rest; then the others; the server's order within. */
        fun ordered(actions: List<CodeCodeAction>): List<CodeCodeAction> {
            fun rank(a: CodeCodeAction): Int = when {
                !a.choosable -> 3
                a.isPreferred -> 0
                a.kind == "quickfix" || a.kind?.startsWith("quickfix.") == true -> 1
                else -> 2
            }
            return actions.withIndex().sortedWith(compareBy({ rank(it.value) }, { it.index })).map { it.value }
        }
    }
}

/**
 * The editor's indent for a file, as the engine indents it (`languages.rs` `Language::indent`): Go uses a tab; the web,
 * data and shell languages two spaces; the rest four. A format request carries these. iOS twin: CodeIndent.
 */
object CodeIndent {
    fun settings(language: String): Pair<Int, Boolean> = when (language) {
        "go" -> 4 to false
        "typescript", "tsx", "javascript", "json", "yaml", "toml", "markdown", "html", "css", "bash", "sql" -> 2 to true
        else -> 4 to true
    }
}

/** A [CodeEditRefusal] carried through a [Result]. */
class CodeEditRefusalException(val refusal: CodeEditRefusal) : Exception(refusal.code)

/** The refusal behind a failed edit [Result]. */
val Result<*>.refusal: CodeEditRefusal?
    get() = (exceptionOrNull() as? CodeEditRefusalException)?.refusal ?: exceptionOrNull()?.let { CodeEditRefusal("failed") }
