package com.usesenko.app.office.sheets.core

import android.util.Log
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.lang.ref.PhantomReference
import java.lang.ref.ReferenceQueue
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.ThreadFactory
import java.util.concurrent.TimeUnit

/**
 * One GridCraft workbook in libsenko_core (`ss_call`, see src/shared/core/include/senko_sheets.h;
 * iOS: SheetsEngine.swift).
 *
 * Prefer `SheetsEngine.open(...).use { ... }` or an explicit [close]: the core holds at most 4
 * workbooks. An engine dropped without [close] is closed too, but only after the GC reclaims it
 * (as iOS's `deinit` does, later), so its slot comes back late.
 *
 * Threading: never call `ss_call` on the main thread. The core runs every call, `SS_RELEASE`
 * included, on one worker thread behind one lock, so even a short call waits behind a long one
 * (a PDF save, a 128 MiB open) on any session. Every call therefore runs on one shared core
 * thread (a single-threaded executor), and [perform] throws anywhere else. Callers just suspend.
 * A call that was queued always runs, and its result or exception reaches the caller even when
 * the caller is cancelled meanwhile, so an applied edit is never lost (its revision with it).
 * [close] never blocks: it queues `SS_CLOSE` behind the calls already queued.
 */
class SheetsEngine private constructor(session: Long, val openSheetWarnings: List<SheetWarning>) : AutoCloseable {
    /** The R2 strings ([SheetWarning] `messages`). */
    val openWarnings: List<String> get() = openSheetWarnings.messages

    class Output(val bytes: ByteArray, val revision: Long) {
        fun text(): String = bytes.toString(Charsets.UTF_8)
        fun json(): JSONObject = JSONObject(text())

        /** For [commands], whose answer is a JSON array. */
        fun jsonArray(): JSONArray = JSONArray(text())
    }

    /** A saved file: the open's warnings, then this save's ([sheetWarnings]), and the bytes. */
    /** [pages] is a PDF's page count, null for the other formats. */
    class Saved(val format: String, val sheetWarnings: List<SheetWarning>, val bytes: ByteArray, val pages: Int? = null) {
        /** The R2 strings ([SheetWarning] `messages`). */
        val warnings: List<String> get() = sheetWarnings.messages
    }

    /** `code` is the engine's error code (`invalid`, `stale`, `limit`, `broken`, `encrypted`,
     *  `unsupported`, `unreadable`, `blocked`, `engine`), or "" when none came back. [reason] is a
     *  refused sheet name's rule (`empty`, `too_long`, `invalid_char`, `apostrophe`, `reserved`,
     *  `duplicate`; editing-commands.md), null otherwise. */
    class BridgeException(val status: Int, val code: String, message: String, val reason: String? = null) : RuntimeException(message)

    /** The session id, outside the engine so the reclaimer can close it after the engine is gone. */
    private class Slot(var session: Long)

    /** Enqueued when the GC reclaims its engine; [drain] then closes the slot's session. */
    private class Reclaim(engine: SheetsEngine, val slot: Slot) : PhantomReference<SheetsEngine>(engine, reclaimed)

    /** Read and written only on the core thread (the constructor runs there too). */
    private val slot = Slot(session)
    private val reclaim = Reclaim(this, slot).also { track(it) }

    suspend fun run(json: String, revision: Long): Output = call(RUN, revision, json.toByteArray())
    suspend fun edit(json: String, revision: Long): Output = call(EDIT, revision, json.toByteArray())
    suspend fun prepareEdit(json: String, revision: Long): Output = call(PREPARE_EDIT, revision, json.toByteArray())

    /** The chat agent's queries (`SS_AGENT`): `{"op":"outline"}`, `{"op":"read",…}`,
     *  `{"op":"check_edit","commands":[…]}` or `{"op":"summarize","before":N}`. No revision check;
     *  the [Output] is the JSON reply (src/shared/sheets/agent.md). */
    suspend fun agent(request: String): Output = call(AGENT, 0, request.toByteArray())

    /** `{"revision","results"}`: the prepared batch's per-command results. */
    suspend fun commitEdit(revision: Long): Output = call(COMMIT_EDIT, revision)
    suspend fun cancelEdit() { call(CANCEL_EDIT) }
    suspend fun viewport(json: String): Output = call(VIEWPORT, 0, json.toByteArray())

    /** `SS_LAYOUT`'s raw answer: `{"sheet"?}`, or null for the active sheet. */
    suspend fun layoutJson(json: String? = null): Output = call(LAYOUT, 0, json?.toByteArray())

    /** One chart as a display list (`SS_CHART_RENDER`): `{"sheet"?,"chart","width","height",
     *  "scale"?,"appearance"?}`, with `chart` an id from the layout's `charts`. Reads only; the
     *  items are in points (senko_sheets.h). */
    suspend fun chartRender(request: String): Output = call(CHART_RENDER, 0, request.toByteArray())

    /** A rectangle of cells with their styles and sizes (at most 10,000 cells), parsed on the core thread. */
    suspend fun viewport(request: SheetViewport.Request): SheetViewport =
        parsed(VIEWPORT, request.json(), SheetJson::viewport)

    /** A sheet's geometry for a virtualized grid ([sheet] null: the active sheet), parsed on the core thread. */
    suspend fun layout(sheet: Int? = null): SheetLayout =
        parsed(LAYOUT, sheet?.let { JSONObject().put("sheet", it).toString() }, SheetJson::layout)

    /** The sheet tabs (from `SS_INSPECT`), parsed on the core thread. */
    suspend fun sheets(): SheetList = parsed(INSPECT, null, SheetJson::sheets)
    suspend fun inspect(): Output = call(INSPECT)
    suspend fun commands(): Output = call(COMMANDS)
    suspend fun setLocale(json: String) { call(SET_LOCALE, 0, json.toByteArray()) }

    /** `xlsx`, `xlsm`, `csv`, `tsv` or `pdf`. The warnings include [openSheetWarnings]. */
    /** [format] is `xlsx`, `xlsm`, `csv`, `tsv` or `pdf`, or a PDF's options as JSON:
     *  `{"format":"pdf","sheet"?,"sheets"?,"range"?,"fit"?,"orientation"?,"paper"?}`
     *  (senko_sheets.h, SS_SAVE_AS). */
    suspend fun save(format: String): Saved = onCore {
        val bytes = perform(SAVE_AS, slot.session, 0, format.toByteArray()).bytes
        if (bytes.size < 4) throw BridgeException(ENGINE, "engine", "Incomplete save.")
        val length = (bytes[0].toInt() and 0xFF) or ((bytes[1].toInt() and 0xFF) shl 8) or
            ((bytes[2].toInt() and 0xFF) shl 16) or ((bytes[3].toInt() and 0xFF) shl 24)
        if (length < 0 || length > bytes.size - 4) throw BridgeException(ENGINE, "engine", "Invalid save metadata.")
        val meta = try {
            JSONObject(String(bytes, 4, length, Charsets.UTF_8))
        } catch (e: org.json.JSONException) {
            throw BridgeException(ENGINE, "engine", "Invalid save metadata.")
        }
        val warnings = try {
            SheetJson.warnings(meta.getJSONArray("warnings"))
        } catch (e: org.json.JSONException) {
            throw BridgeException(ENGINE, "engine", "Invalid save metadata.")
        }
        val pages = if (meta.has("pages")) meta.getInt("pages") else null
        Saved(meta.optString("format", format), warnings, bytes.copyOfRange(4 + length, bytes.size), pages)
    }

    /** Queues `SS_CLOSE` on the core thread and returns at once. Later calls fail with [HANDLE]. */
    override fun close() {
        executor.execute {
            untrack(reclaim)
            closeSession(slot)
        }
    }

    private suspend fun call(action: Int, revision: Long = 0, input: ByteArray? = null): Output =
        onCore { perform(action, slot.session, revision, input).output() }

    /** Calls [action] and parses its answer on the core thread, so a large viewport is never parsed
     *  on the caller's (main) thread. A malformed answer throws `engine`. */
    private suspend fun <T> parsed(action: Int, input: String?, parse: (JSONObject) -> T): T = onCore {
        val bytes = perform(action, slot.session, 0, input?.toByteArray()).bytes
        try {
            parse(JSONObject(bytes.toString(Charsets.UTF_8)))
        } catch (e: org.json.JSONException) {
            throw BridgeException(ENGINE, "engine", "Unreadable answer: ${e.message}")
        }
    }

    companion object {
        // Actions and statuses from senko_sheets.h. Never renumber.
        const val CREATE = 1; const val OPEN = 2; const val RUN = 3; const val EDIT = 4
        const val PREPARE_EDIT = 5; const val COMMIT_EDIT = 6; const val CANCEL_EDIT = 7
        const val VIEWPORT = 8; const val INSPECT = 9; const val COMMANDS = 10; const val SAVE_AS = 11
        const val SET_LOCALE = 12; const val FORMAT = 13; const val CLOSE = 14; const val RELEASE = 15
        const val VERSION = 16; const val LAYOUT = 17; const val CHART_RENDER = 18
        const val AGENT = 19
        const val OK = 0; const val INVALID = 1; const val HANDLE = 2; const val STALE = 3
        const val LIMIT = 4; const val ENGINE = 5; const val PANIC = 6; const val BLOCKED = 7

        private const val TAG = "SheetsEngine"

        /** How often the core thread looks for reclaimed engines while any engine is open. */
        private const val TICK_SECONDS = 10L

        @Volatile private var coreThread: Thread? = null

        /** The one thread every `ss_call` runs on, shared by all workbooks. Tasks with no delay
         *  run in submission order. */
        private val executor = ScheduledThreadPoolExecutor(1, ThreadFactory { work ->
            Thread(work, "senko-sheets-core").apply {
                isDaemon = true
                priority = Thread.NORM_PRIORITY
                coreThread = this
            }
        })
        private val dispatcher = executor.asCoroutineDispatcher()

        /** Engines the GC has reclaimed. Polled only on the core thread. */
        private val reclaimed = ReferenceQueue<SheetsEngine>()

        /** Keeps each open engine's [Reclaim] reachable until it is closed. Core thread only. */
        private val tracked = HashSet<Reclaim>()
        private var ticking = false

        /** Whether the caller is the core thread; [perform] throws when it isn't. */
        internal val isOnCoreThread: Boolean get() = Thread.currentThread() === coreThread

        /**
         * Runs [work] on the core thread, whatever the caller's thread (main included), after
         * closing any reclaimed engines. NonCancellable outside the dispatch: once queued, the
         * work runs and its result or exception always comes back (no prompt cancellation).
         */
        internal suspend fun <T> onCore(work: () -> T): T =
            withContext(NonCancellable) { withContext(dispatcher) { drain(); work() } }

        /** Closes reclaimed engines, then counts the engines still open (for tests). */
        internal suspend fun trackedEngines(): Int = onCore { tracked.size }

        /** A blank workbook. */
        suspend fun create(): SheetsEngine = onCore { adopt(perform(CREATE)) { emptyList() } }

        /** Opens file bytes. [name] (1 to 240 UTF-8 bytes, no slashes) picks the format when the bytes don't. */
        suspend fun open(name: String, file: ByteArray): SheetsEngine {
            val encoded = name.toByteArray()
            if (encoded.isEmpty() || encoded.size > 240) throw BridgeException(INVALID, "invalid", "Use a file name of 1 to 240 bytes.")
            val packet = ByteArray(2 + encoded.size + file.size)
            packet[0] = (encoded.size and 0xFF).toByte()
            packet[1] = (encoded.size shr 8).toByte()
            encoded.copyInto(packet, 2)
            file.copyInto(packet, 2 + encoded.size)
            return onCore {
                adopt(perform(OPEN, input = packet)) { opened -> decodeOpenWarnings(opened.bytes) }
            }
        }

        /**
         * `SS_OPEN`'s warnings. They decide what a save would lose, so an answer without readable
         * ones throws `engine` ("Invalid open metadata.") rather than passing as a file without
         * warnings; [adopt] then closes the session.
         */
        internal fun decodeOpenWarnings(bytes: ByteArray): List<SheetWarning> = try {
            SheetJson.warnings(JSONObject(bytes.toString(Charsets.UTF_8)).getJSONArray("warnings"))
        } catch (e: org.json.JSONException) {
            throw BridgeException(ENGINE, "engine", "Invalid open metadata.")
        }

        /** Stateless number formatting (`SS_FORMAT`), for previews and conformance tests. */
        suspend fun format(json: String): Output = onCore { perform(FORMAT, input = json.toByteArray()).output() }

        suspend fun version(): Output = onCore { perform(VERSION).output() }

        /** Wraps a session the core just made. If anything fails before the engine exists, the
         *  session is closed again, so it never strands a slot. */
        private fun adopt(made: SheetsNativeResult, warnings: (SheetsNativeResult) -> List<SheetWarning>): SheetsEngine =
            try {
                SheetsEngine(made.session, warnings(made))
            } catch (t: Throwable) {
                closeSession(Slot(made.session))
                throw t
            }

        private fun track(reclaim: Reclaim) {
            check(isOnCoreThread) { "Sheets engines are made on the core thread" }
            tracked += reclaim
            if (!ticking) {
                ticking = true
                executor.schedule(Runnable { tick() }, TICK_SECONDS, TimeUnit.SECONDS)
            }
        }

        private fun untrack(reclaim: Reclaim) {
            tracked -= reclaim
            reclaim.clear()
        }

        /** The periodic look for reclaimed engines; it stops once no engine is open. */
        private fun tick() {
            drain()
            if (tracked.isEmpty()) ticking = false else executor.schedule(Runnable { tick() }, TICK_SECONDS, TimeUnit.SECONDS)
        }

        /** Closes the session of every engine the GC reclaimed without a close(). Core thread only. */
        private fun drain() {
            while (true) {
                val gone = reclaimed.poll() as Reclaim? ?: return
                if (tracked.remove(gone)) closeSession(gone.slot)
            }
        }

        /** Sends `SS_CLOSE` once per slot. A failure is logged at warning level (status and code only,
         *  never document content). */
        private fun closeSession(slot: Slot) {
            val session = slot.session
            if (session == 0L) return
            slot.session = 0
            try {
                perform(CLOSE, session)
            } catch (e: BridgeException) {
                Log.w(TAG, "SS_CLOSE failed: status ${e.status}, code ${e.code}")
            } catch (e: RuntimeException) {
                Log.w(TAG, "SS_CLOSE failed: ${e.javaClass.simpleName}")
            }
        }

        private fun SheetsNativeResult.output() = Output(bytes, revision)

        /** The only caller of `ss_call`. Throws [BridgeException] unless the call succeeded. */
        private fun perform(action: Int, id: Long = 0, revision: Long = 0, input: ByteArray? = null): SheetsNativeResult {
            check(isOnCoreThread) { "ss_call must run on the Sheets core thread, never ${Thread.currentThread().name}" }
            val r = SheetsNative.call(action, id, revision, input)
                ?: throw BridgeException(PANIC, "", "The native call for action $action failed in the JVM.")
            if (r.status != OK) {
                val info = runCatching { JSONObject(r.bytes.toString(Charsets.UTF_8)) }.getOrNull()
                throw BridgeException(
                    r.status, info?.optString("code").orEmpty(), info?.optString("message").orEmpty(),
                    info?.takeIf { it.has("reason") && !it.isNull("reason") }?.optString("reason"),
                )
            }
            return r
        }
    }
}
