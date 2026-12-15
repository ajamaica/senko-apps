package com.usesenko.app.office.sheets.agent

import com.usesenko.app.office.sheets.SheetFiles
import com.usesenko.app.office.sheets.SheetsSession
import com.usesenko.app.office.sheets.core.SheetWarning
import com.usesenko.app.office.sheets.core.SheetsEngine
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * A `senko-sheets` refusal with one of the stable codes (src/shared/sheets/agent.md "Errors"): `not_found`,
 * `permission`, `stale`, `invalid`, `blocked`, `limit` or `engine`, and a message the model can act on.
 */
class SheetsAgentFailure(val code: String, override val message: String) : Exception(message) {
    companion object {
        /** An engine error as agent.md maps it: the code (SS_HANDLE as `engine` with its own words) and the engine's message. */
        fun of(e: SheetsEngine.BridgeException, fallback: String = "The Sheets engine couldn't do this."): SheetsAgentFailure {
            if (e.status == SheetsEngine.HANDLE) return SheetsAgentFailure("engine", SheetsAgent.CLOSED_MESSAGE)
            val message = e.message?.takeIf { it.isNotBlank() } ?: fallback
            return SheetsAgentFailure(code(e), message)
        }

        fun code(e: SheetsEngine.BridgeException): String = when {
            e.status == SheetsEngine.HANDLE || e.status == SheetsEngine.PANIC -> "engine"
            e.code in setOf("invalid", "stale", "limit", "blocked") -> e.code
            e.code.isNotEmpty() -> "engine"
            e.status == SheetsEngine.STALE -> "stale"
            e.status == SheetsEngine.INVALID -> "invalid"
            e.status == SheetsEngine.LIMIT -> "limit"
            e.status == SheetsEngine.BLOCKED -> "blocked"
            else -> "engine"
        }
    }
}

/**
 * What a live editor offers the agent (agent.md "Sessions and revisions"): SheetsModel implements it for a file open
 * on a Sheets screen ([com.usesenko.app.office.OfficeOpenDocuments.sheetEditor]); tests fake it. Main thread.
 */
interface SheetsAgentEditor {
    val file: File

    /** Runs [block] with the editor's session in its lane, after every change queued before it; null once closed. */
    suspend fun <T> agentSession(block: suspend (SheetsSession) -> T): T?

    /**
     * The agent's edit through the editor ("How an edit runs" 2), in agent.md's "Order of checks": U-3, then in one lane
     * step the stale check against [expected] and `check_edit`, then the user's draft committed, then in the lane the
     * stale check again, prepare, write, commit (a refused commit writes the kept bytes back and cancels), refresh, and
     * the "Senko edited this sheet" note with Undo. [batch] is the batch text as given. Throws [SheetsAgentFailure].
     */
    suspend fun agentEdit(batch: String, expected: Long?): SheetsAgentEdits.Outcome
}

/** Shared rules and texts of `senko-sheets` (agent.md). No Android types. */
object SheetsAgent {
    const val TOOL = "senko-sheets"

    /** The permission entry writes check: a dedicated "Sheets", as Slides has "Slides" (agent.md "Permissions"). */
    const val PERMISSION = "sheets"
    val CODES = setOf("not_found", "permission", "stale", "invalid", "blocked", "limit", "engine")

    /** U-3 on a file open in Sheets: the agent never prompts; the user decides in the editor. */
    const val U3_MESSAGE = "This file has content saving would remove; the user must choose Keep Editing or Edit a Copy first."

    /** U-3 on a file that isn't open: `--copy` edits a copy instead. */
    const val U3_CLOSED_MESSAGE =
        "This file has content saving would remove. Edit a copy with --copy, or ask the user to open it in Sheets and choose Keep Editing."

    /** SS_HANDLE: the session closed under the call (the editor closed). */
    const val CLOSED_MESSAGE = "The spreadsheet closed while Senko was using it. Try again."

    const val DENIED_MESSAGE =
        "Permission denied: the user didn't allow senko-sheets to change spreadsheets. Nothing was written. To change permissions: [Open Permissions](senko://settings/permissions)"
    const val TIMED_OUT_MESSAGE =
        "Permission denied: the request for 'senko-sheets' timed out. Nothing was written. To change permissions: [Open Permissions](senko://settings/permissions)"

    /**
     * export's `warnings` (agent.md "export"): the save's `dropped` and `changed` warnings, never `kept`, once per code in
     * the save's order, as `{code, summary}` (the message when the summary is missing or blank). iOS:
     * `SheetsCommand.exportWarnings`.
     */
    fun exportWarnings(warnings: List<SheetWarning>): JSONArray {
        val out = JSONArray()
        val seen = HashSet<String>()
        for (w in warnings) {
            if (w.effect == SheetWarning.Effect.KEPT || !seen.add(w.code)) continue
            out.put(JSONObject().put("code", w.code).put("summary", w.summary?.takeIf(String::isNotBlank) ?: w.message))
        }
        return out
    }

    /** `permission`'s text for an edit of an Excel 97-2003 file without --copy (agent.md "Excel 97-2003 files"), open or not. */
    const val XLS_MESSAGE = "This is an Excel 97-2003 (.xls) workbook, which Senko can't save. Edit a copy with --copy (it is saved as .xlsx)."

    fun staleMessage(expected: Long, revision: Long) = "The spreadsheet changed (revision $expected is now $revision). Read it again and retry."
    fun writeFailedMessage(name: String) = "Couldn't write '$name'. Nothing was changed."
    fun commitRefusedMessage(name: String) = "Couldn't keep the edit to '$name'. Nothing was changed."

    /** A refused commit whose restore failed too: the file may hold the edit the workbook dropped (final review M14). */
    fun restoreFailedMessage(name: String) = "Couldn't keep the edit to '$name', and Senko couldn't restore the file. Ask the user to check it."

    /** The batch (`--commands` or `--commands-file`) holds at most this much text. */
    const val MAX_INPUT_BYTES = 1 shl 20

    /** The largest file the agent opens (the engine's own open limit is 128 MiB). */
    const val MAX_FILE_BYTES = 128L shl 20

    /** U-3's list for a workbook opened as [file]: what saving it in its own format would remove. */
    fun dropped(session: SheetsSession, file: File): List<SheetFiles.Listed> =
        SheetFiles.droppedList(session.openWarnings, SheetFiles.saveFormat(file))

    /** `{"op":"outline"}`, with `"open": true` for an editor's session. */
    fun outline(open: Boolean = false): JSONObject = JSONObject().put("op", "outline").apply { if (open) put("open", true) }

    /** `{"op":"read",...}`: [sheet] and [range] only when given; `"open": true` for an editor's session. */
    fun read(sheet: String?, range: String?, formulas: Boolean, open: Boolean = false): JSONObject = JSONObject().put("op", "read").apply {
        sheet?.let { put("sheet", it) }
        range?.let { put("range", it) }
        put("formulas", formulas)
        if (open) put("open", true)
    }

    /** `check_edit` with the batch text spliced in as given, never re-serialized (agent.md "The batch"). */
    fun checkEdit(batch: String): String = "{\"op\":\"check_edit\",\"commands\":$batch}"

    fun summarize(before: Long): JSONObject = JSONObject().put("op", "summarize").put("before", before)

    /** Runs an `SS_AGENT` request and parses its reply; an engine error becomes a [SheetsAgentFailure]. */
    suspend fun ask(session: SheetsSession, request: JSONObject): JSONObject = ask(session, request.toString())

    suspend fun ask(session: SheetsSession, request: String): JSONObject {
        val text = try {
            session.agent(request)
        } catch (e: SheetsEngine.BridgeException) {
            throw SheetsAgentFailure.of(e)
        }
        return try {
            JSONObject(text)
        } catch (e: org.json.JSONException) {
            throw SheetsAgentFailure("engine", "The Sheets engine gave an unreadable answer.")
        }
    }

    /**
     * Checks a batch with the engine's allowlist (`check_edit`): `{"allowed": false, "code", "message"}` (or an engine
     * error) is thrown as [SheetsAgentFailure] with that code.
     */
    suspend fun check(session: SheetsSession, batch: String) {
        val reply = ask(session, checkEdit(batch))
        if (reply.optBoolean("allowed", true)) return
        val code = reply.optString("code").takeIf { it in CODES } ?: "blocked"
        val message = reply.optString("message").takeIf { it.isNotBlank() } ?: "Senko can't run these commands on a spreadsheet."
        throw SheetsAgentFailure(code, message)
    }

    /**
     * The batch text as given, after the host's own checks: at most 1 MiB (`limit`), and a JSON array of objects
     * (`invalid`). Its count and commands are the engine's to check (`check_edit`).
     */
    fun batch(text: String): String {
        if (text.toByteArray(Charsets.UTF_8).size > MAX_INPUT_BYTES) throw SheetsAgentFailure("limit", "The batch is larger than 1 MiB.")
        val array = try {
            JSONArray(text.trim())
        } catch (e: org.json.JSONException) {
            null
        }
        if (array == null || (0 until array.length()).any { array.opt(it) !is JSONObject }) {
            throw SheetsAgentFailure("invalid", "The batch must be a JSON array of {\"id\", \"params\"} commands.")
        }
        return text
    }

    /** [batch] with `sheet.rename` of the first sheet before it, spliced into the text (create's `--sheet-name`). */
    fun withRename(name: String, batch: String?): String {
        // Written by hand, so the key order is agent.md's on every JSON library.
        val rename = "{\"id\":\"sheet.rename\",\"params\":{\"sheet\":0,\"name\":${JSONObject.quote(name)}}}"
        val inner = batch?.trim()?.removePrefix("[")?.trim()
        return when {
            inner == null || inner.startsWith("]") -> "[$rename]"
            else -> "[$rename,$inner"
        }
    }

    /**
     * One line of what an edit changed, for people (Ask Senko's card). [Sheet] is a changed sheet from `summarize`'s
     * `sheets`: its [Sheet.change] (`added`, `removed`, else edited), name, ranges ([Sheet.where], A1 text, the same in
     * every language) and `also` items (agent.md's fixed words, which the card translates). [Text] is the engine's
     * `summary` sentences when no sheet changed (workbook-only changes), shown as they are.
     */
    sealed interface ChangeLine {
        val english: String

        data class Sheet(val change: String, val name: String, val where: String, val also: List<String>) : ChangeLine {
            override val english: String get() = when (change) {
                "added" -> "Added '$name'" + if (where.isNotEmpty()) ": $where" else ""
                "removed" -> "Removed '$name'"
                else -> "'$name'" + (if (where.isNotEmpty()) ": $where" else "") + also.joinToString("") { ", $it" }
            }
        }

        data class Text(override val english: String) : ChangeLine
    }

    /**
     * What changed, for people: one line per changed sheet from `summarize`'s `sheets` (`'Data': A1:B3, D5`,
     * `Added 'Notes'`, `Removed 'Old'`), else its `summary` sentences.
     */
    fun changeLines(summary: JSONObject?): List<ChangeLine> {
        summary ?: return emptyList()
        val sheets = summary.optJSONArray("sheets")
        val lines = ArrayList<ChangeLine>()
        if (sheets != null) {
            for (i in 0 until sheets.length()) {
                val sheet = sheets.optJSONObject(i) ?: continue
                val ranges = sheet.optJSONArray("ranges")?.let { a -> List(a.length()) { a.optString(it) } }.orEmpty()
                val more = sheet.optInt("moreRanges", 0)
                val where = (ranges.take(5) + listOfNotNull(if (more > 0) "+$more" else null)).joinToString(", ")
                val also = sheet.optJSONArray("also")?.let { a -> List(a.length()) { a.optString(it) } }.orEmpty()
                lines += ChangeLine.Sheet(sheet.optString("change"), sheet.optString("name"), where, also)
            }
        }
        if (lines.isNotEmpty()) return lines
        val text = summary.optString("summary").takeIf { it.isNotBlank() && summary.optBoolean("changed", true) } ?: return emptyList()
        return listOf(ChangeLine.Text(text))
    }

    /** [changeLines] in English, as the engine words them. */
    fun summaryLines(summary: JSONObject?): List<String> = changeLines(summary).map { it.english }
}
