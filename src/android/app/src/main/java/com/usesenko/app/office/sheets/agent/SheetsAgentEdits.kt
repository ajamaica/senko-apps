package com.usesenko.app.office.sheets.agent

import com.usesenko.app.office.sheets.SheetsSession
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/**
 * One agent edit (spec §2 ruling 13: all or nothing, one "Senko Edit" undo step), as src/shared/sheets/agent.md "How an
 * edit runs" gives it: the engine's allowlist (`check_edit`, the batch text spliced in as given) first, then
 * - [live], for a file open in Sheets, in its editor's lane: `SS_PREPARE_EDIT` at the editor's revision, the file's
 *   bytes kept, the new ones written, `SS_COMMIT_EDIT`; a failed write cancels, and a refused commit writes the kept
 *   bytes back and cancels, both reporting `engine`;
 * - [headless], for a closed file: `SS_EDIT`, then `SS_SAVE_AS` in the file's format, written by the caller;
 * then `summarize` from the revision before. No Android types.
 */
object SheetsAgentEdits {
    /** The edit kept: the new [revision], the per-command [results] (as the engine capped them), and the `summarize` reply. */
    data class Outcome(val before: Long, val revision: Long, val results: JSONArray?, val summary: JSONObject?) {
        /** `summarize`'s `sheets`: what changed, per sheet. */
        val changes: JSONArray? get() = summary?.optJSONArray("sheets")

        /** `summarize`'s English `summary`. */
        val text: String? get() = summary?.optString("summary")?.takeIf { it.isNotBlank() }
    }

    /**
     * The live edit. [format] is the file's save format: `SS_PREPARE_EDIT` answers `.xlsx` bytes, so a `.xlsm` or `.csv`
     * file is saved in its own format (`SS_SAVE_AS`, which a pending edit allows) before [write]. [keep] reads the file's
     * current bytes before the write, for a refused commit to put back. [name] is the file name in messages.
     */
    suspend fun live(
        session: SheetsSession,
        revision: Long,
        batch: String,
        format: String,
        name: String,
        /** The caller already ran `check_edit` (the live editor checks before committing the user's draft). */
        checked: Boolean = false,
        keep: suspend () -> ByteArray?,
        write: suspend (ByteArray) -> Unit,
    ): Outcome {
        if (!checked) SheetsAgent.check(session, batch)
        val prepared = try {
            session.prepareEdit(batch, revision)
        } catch (e: SheetsEngine.BridgeException) {
            throw SheetsAgentFailure.of(e)
        }
        // From here the engine holds a pending edit: it is kept or dropped, whatever happens to the caller.
        return withContext(NonCancellable) {
            val bytes = try {
                if (format == "xlsx") prepared else session.save(format).bytes
            } catch (e: SheetsEngine.BridgeException) {
                cancel(session)
                throw SheetsAgentFailure.of(e)
            }
            // No write without the bytes to put back: a refused commit must leave the file as it was (final review M14).
            val kept = try {
                keep()
            } catch (e: Exception) {
                cancel(session)
                throw SheetsAgentFailure("engine", SheetsAgent.writeFailedMessage(name))
            }
            try {
                write(bytes)
            } catch (e: Exception) {
                cancel(session)
                throw SheetsAgentFailure("engine", SheetsAgent.writeFailedMessage(name))
            }
            val reply = try {
                session.commitEdit(revision)
            } catch (e: SheetsEngine.BridgeException) {
                // The file holds the edit the engine won't keep: the kept bytes go back, then the edit is dropped.
                val restored = kept?.let { runCatching { write(it) }.isSuccess } ?: true
                cancel(session)
                throw SheetsAgentFailure("engine", if (restored) SheetsAgent.commitRefusedMessage(name) else SheetsAgent.restoreFailedMessage(name))
            }
            val next = reply.optLong("revision", revision)
            Outcome(revision, next, reply.optJSONArray("results"), summarize(session, revision))
        }
    }

    /** The headless edit: `SS_EDIT` at the session's revision, the [format] saved and written by [write]. */
    suspend fun headless(session: SheetsSession, batch: String, format: String, name: String, write: suspend (ByteArray) -> Unit): Outcome {
        SheetsAgent.check(session, batch)
        val before = session.revision()
        val reply = try {
            session.edit(batch, before)
        } catch (e: SheetsEngine.BridgeException) {
            throw SheetsAgentFailure.of(e)
        }
        val bytes = try {
            session.save(format).bytes
        } catch (e: SheetsEngine.BridgeException) {
            throw SheetsAgentFailure.of(e)
        }
        try {
            write(bytes)
        } catch (e: CancellationException) {
            throw e
        } catch (e: SheetsAgentFailure) {
            throw e
        } catch (e: Exception) {
            throw SheetsAgentFailure("engine", SheetsAgent.writeFailedMessage(name))
        }
        val next = reply.optLong("revision", session.revision())
        return Outcome(before, next, reply.optJSONArray("results"), summarize(session, before))
    }

    private suspend fun summarize(session: SheetsSession, before: Long): JSONObject? = try {
        SheetsAgent.ask(session, SheetsAgent.summarize(before))
    } catch (e: SheetsAgentFailure) {
        null
    }

    private suspend fun cancel(session: SheetsSession) {
        runCatching { session.cancelEdit() }
    }
}
