package com.usesenko.app.office.docs.core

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
 * One WordCraft document in libsenko_core (`wd_call`, see src/shared/core/include/senko_docs.h;
 * iOS: DocsEngine.swift). The agent tool (`senko-docs`) uses it through [DocsEngineCore] (D3); the
 * editors move onto it in D2.
 *
 * Prefer `DocsEngine.open(...).use { ... }` or an explicit [close]: the core holds at most 4
 * documents. An engine dropped without [close] is closed too, but only after the GC reclaims it.
 *
 * Threading: never call `wd_call` on the main thread. The core runs every call, `WD_RELEASE`
 * included, on one worker thread behind one lock, so even a short call waits behind a long one
 * (a PDF save, a 128 MiB open) on any document. Every call therefore runs on one shared core
 * thread (a single-threaded executor), and [perform] throws anywhere else. Callers just suspend.
 * A call that was queued always runs, and its result or exception reaches the caller even when
 * the caller is cancelled meanwhile, so an applied edit is never lost (its revision with it).
 * [close] never blocks: it queues `WD_CLOSE` behind the calls already queued.
 *
 * Fonts: before the first document is created or opened, the core thread feeds WordCraft the
 * host's font files once per process ([DocsFontFeed], design §7.2).
 */
class DocsEngine private constructor(session: Long, val openWarnings: List<String>, val encrypted: Boolean) : AutoCloseable {
    class Output(val bytes: ByteArray, val revision: Long) {
        fun text(): String = bytes.toString(Charsets.UTF_8)
        fun json(): JSONObject = JSONObject(text())

        /** For [commands], whose answer is a JSON array. */
        fun jsonArray(): JSONArray = JSONArray(text())
    }

    /** A saved file: the open's warnings, then this save's, whether it is encrypted with the
     *  document's password (only a .docx of a protected document), and the bytes. */
    class Saved(val format: String, val warnings: List<String>, val encrypted: Boolean, val bytes: ByteArray)

    /** An area of a page drawn as premultiplied RGBA, row by row. */
    class Raster(val page: Int, val pages: Int, val width: Int, val height: Int, val premultiplied: Boolean, val pixels: ByteArray)

    /** `code` is the engine's error code (`invalid`, `stale`, `limit`, `broken`, `encrypted`,
     *  `unsupported`, `unreadable`, `blocked`, `engine`), or "" when none came back. */
    class BridgeException(val status: Int, val code: String, message: String, val ids: List<String> = emptyList()) : RuntimeException(message)

    /** `WD_PREPARE_AGENT_EDIT`'s answer: the summary JSON (`{"revision","blocks","plainText","changed"}`)
     *  and the .docx to persist before [commitEdit]. */
    class PreparedEdit(val summary: String, val docx: ByteArray)

    /** The session id, outside the engine so the reclaimer can close it after the engine is gone. */
    private class Slot(var session: Long)

    /** Enqueued when the GC reclaims its engine; [drain] then closes the slot's session. */
    private class Reclaim(engine: DocsEngine, val slot: Slot) : PhantomReference<DocsEngine>(engine, reclaimed)

    /** Read and written only on the core thread (the constructor runs there too). */
    private val slot = Slot(session)
    private val reclaim = Reclaim(this, slot).also { track(it) }

    /** `{"id","params"}` at the current revision -> `{"result","revision","requests"}`. */
    suspend fun run(json: String, revision: Long): Output = call(RUN, revision, json.toByteArray())

    /** `[{"id","params"},...]`, all or nothing, one undo step ("Senko Edit") -> `{"results","revision"}`. */
    suspend fun edit(json: String, revision: Long): Output = call(EDIT, revision, json.toByteArray())

    /** As [edit]; `bytes` is the .docx to persist before [commitEdit] (or [cancelEdit]). */
    suspend fun prepareEdit(json: String, revision: Long): Output = call(PREPARE_EDIT, revision, json.toByteArray())
    suspend fun commitEdit(revision: Long): Output = call(COMMIT_EDIT, revision)
    suspend fun cancelEdit() { call(CANCEL_EDIT) }

    /** A page's display list (0-based): `{"page","pages","number","width","height","items"}` in points. */
    suspend fun page(index: Int): Output = call(PAGE, 0, JSONObject().put("page", index).toString().toByteArray())

    /** `{"page","x","y","story"?}` -> `{"pos"}`, or `{"pos","pageHint"?}` -> `{"caret"}`. */
    suspend fun hit(json: String): Output = call(HIT, 0, json.toByteArray())
    suspend fun inspect(): Output = call(INSPECT)

    /** `WD_FONT_NEEDS`: `{"scripts":[{"script","chars"}],"languages","checked"}` (ISO 15924 codes). */
    suspend fun fontNeeds(): Output = call(FONT_NEEDS)

    /**
     * Fonts on demand (D2 gate a): feeds what this document's text needs that no fed font covers.
     * null when nothing was missing. Open documents lay out again with what was added.
     */
    suspend fun feedMissingFonts(): DocsFontFeed.Report? {
        val scripts = fontNeeds().json().optJSONArray("scripts") ?: return null
        val codes = (0 until scripts.length()).mapNotNull { scripts.optJSONObject(it)?.optString("script") }
        if (codes.isEmpty()) return null
        return onCore { DocsFontFeed.feedScripts(codes, add = ::addFontHere) }
    }
    suspend fun commands(): Output = call(COMMANDS)

    // The AI actions (WD_READ_BLOCKS..WD_DRAFT_TEXT, 17-26; contracts in senko_docs.h).

    /** The body with block ids: `{"format","content","ids","next"?}`; `content` is the agent's Markdown
     *  ([format] "markdown") or `{"blocks":[{"id","block"}]}` ("json"), whole blocks up to the core's
     *  limit, `next` the first block left out. [blocks] picks some; [from] starts at a block. */
    suspend fun readBlocks(format: String = "markdown", blocks: List<String>? = null, from: String? = null): Output {
        val request = JSONObject().put("format", format)
        blocks?.let { request.put("blocks", JSONArray(it)) }
        from?.let { request.put("from", it) }
        return call(READ_BLOCKS, 0, request.toString().toByteArray())
    }

    /** `{"blocks":[{"id","type","style"?,"list"?,"text"}],"plainText"}`. */
    suspend fun outline(): Output = call(OUTLINE)

    /** The ops file's bytes, all or nothing, one undo step ("Senko Edit") ->
     *  `{"revision","blocks","plainText","changed"}`. */
    suspend fun agentEdit(ops: ByteArray, revision: Long): Output = call(AGENT_EDIT, revision, ops)

    /** As [agentEdit], prepared: persist [PreparedEdit.docx], then [commitEdit] (or [cancelEdit]). */
    suspend fun prepareAgentEdit(ops: ByteArray, revision: Long): PreparedEdit = onCore {
        val (meta, docx) = split(perform(PREPARE_AGENT_EDIT, slot.session, revision, ops).bytes, "prepared edit")
        PreparedEdit(meta, docx)
    }

    /** The body's Markdown export. */
    suspend fun markdown(): String = call(MARKDOWN).text()

    /** The body becomes the imported Markdown -> `{"revision","blocks","plainText"}`. */
    suspend fun setMarkdown(markdown: String, revision: Long): Output = call(SET_MARKDOWN, revision, markdown.toByteArray())

    /** `WD_HISTORY_MARK`: remembers where the undo history stands (Senko's first change of a
     *  message). Changes nothing; returns the revision. Stale while an edit is prepared. */
    suspend fun historyMark(): Long = revisionOf(call(HISTORY_MARK))

    /** `WD_HISTORY_SQUASH`: at [expected] (the revision after Senko's last change), every undo step
     *  since the mark becomes one step named [label], back to the marked document; redo is cleared
     *  and the mark used up. Returns the revision, one higher when a step was folded. No mark is
     *  `invalid`; a prepared edit or another revision is `stale`, and keeps the mark. */
    suspend fun historySquash(expected: Long, label: String = "Senko Edit"): Long =
        revisionOf(call(HISTORY_SQUASH, 0, JSONObject().put("expected", expected).put("label", label).toString().toByteArray()))

    /** `WD_HISTORY_UNMARK`: drops the mark, if any, leaving each change its own undo step. */
    suspend fun historyUnmark() { call(HISTORY_UNMARK) }

    private fun revisionOf(output: Output): Long = output.json().optLong("revision", output.revision)

    /** Any action on this document with its raw input, for the conformance replay of
     *  senko-core-abi-cases.json's `ai` list (whose steps carry the bytes as the Rust test sent them). */
    internal suspend fun raw(action: Int, revision: Long, input: ByteArray): Output =
        call(action, revision, input.takeIf { it.isNotEmpty() })

    /** An area of page [page] (in points from its top left) drawn at [scale] pixels per point, at
     *  most 4,194,304 pixels. */
    suspend fun raster(page: Int, x: Double, y: Double, width: Double, height: Double, scale: Double): Raster {
        val area = JSONObject().put("x", x).put("y", y).put("width", width).put("height", height).put("scale", scale)
        val request = JSONObject().put("page", page).put("raster", area).toString().toByteArray()
        return onCore {
            val (meta, pixels) = split(perform(PAGE, slot.session, 0, request).bytes, "raster")
            try {
                val info = JSONObject(meta)
                val raster = Raster(
                    info.getInt("page"), info.getInt("pages"), info.getInt("width"), info.getInt("height"),
                    info.getBoolean("premultiplied"), pixels,
                )
                if (info.getString("format") != "rgba8" || pixels.size.toLong() != raster.width.toLong() * raster.height * 4) {
                    throw BridgeException(ENGINE, "engine", "Invalid raster metadata.")
                }
                raster
            } catch (e: org.json.JSONException) {
                throw BridgeException(ENGINE, "engine", "Invalid raster metadata.")
            }
        }
    }

    /** `docx`, `pdf`, `md`, `odt`, `rtf`, `html` or `txt` ([SAVE_FORMATS]). */
    suspend fun save(format: String): Saved = onCore {
        val (meta, bytes) = split(perform(SAVE_AS, slot.session, 0, format.toByteArray()).bytes, "save")
        try {
            val info = JSONObject(meta)
            Saved(info.getString("format"), strings(info.getJSONArray("warnings")), info.getBoolean("encrypted"), bytes)
        } catch (e: org.json.JSONException) {
            throw BridgeException(ENGINE, "engine", "Invalid save metadata.")
        }
    }

    /** Queues `WD_CLOSE` on the core thread and returns at once. Later calls fail with [HANDLE]. */
    override fun close() {
        executor.execute {
            untrack(reclaim)
            closeSession(slot)
        }
    }

    private suspend fun call(action: Int, revision: Long = 0, input: ByteArray? = null): Output =
        onCore { perform(action, slot.session, revision, input).output() }

    companion object {
        // Actions and statuses from senko_docs.h. Never renumber.
        const val CREATE = 1; const val OPEN = 2; const val RUN = 3; const val EDIT = 4
        const val PREPARE_EDIT = 5; const val COMMIT_EDIT = 6; const val CANCEL_EDIT = 7
        const val PAGE = 8; const val HIT = 9; const val INSPECT = 10; const val COMMANDS = 11
        const val SAVE_AS = 12; const val ADD_FONT = 13; const val CLOSE = 14; const val RELEASE = 15
        const val VERSION = 16
        const val READ_BLOCKS = 17; const val OUTLINE = 18; const val AGENT_EDIT = 19; const val PREPARE_AGENT_EDIT = 20
        const val MARKDOWN = 21; const val SET_MARKDOWN = 22; const val PARSE_MARKDOWN = 23; const val DRAFT_REQUEST = 24
        const val DRAFT_KEEP = 25; const val DRAFT_TEXT = 26
        // D2a: fonts on demand and the host's languages.
        const val FONT_NEEDS = 27; const val SET_LANGUAGES = 28
        // Ask Senko on the chat engine: one Undo per message.
        const val HISTORY_MARK = 29; const val HISTORY_SQUASH = 30; const val HISTORY_UNMARK = 31
        const val OK = 0; const val INVALID = 1; const val HANDLE = 2; const val STALE = 3
        const val LIMIT = 4; const val ENGINE = 5; const val PANIC = 6; const val BLOCKED = 7

        /** What [save] writes. */
        val SAVE_FORMATS = listOf("docx", "pdf", "md", "odt", "rtf", "html", "txt")

        private const val TAG = "DocsEngine"

        /** How often the core thread looks for reclaimed engines while any engine is open. */
        private const val TICK_SECONDS = 10L

        @Volatile private var coreThread: Thread? = null

        /** The one thread every `wd_call` runs on, shared by all documents. Tasks with no delay run
         *  in submission order. */
        private val executor = ScheduledThreadPoolExecutor(1, ThreadFactory { work ->
            Thread(work, "senko-docs-core").apply {
                isDaemon = true
                priority = Thread.NORM_PRIORITY
                coreThread = this
            }
        })
        private val dispatcher = executor.asCoroutineDispatcher()

        /** Engines the GC has reclaimed. Polled only on the core thread. */
        private val reclaimed = ReferenceQueue<DocsEngine>()

        /** Keeps each open engine's [Reclaim] reachable until it is closed. Core thread only. */
        private val tracked = HashSet<Reclaim>()
        private var ticking = false

        /** The font feed's report once it ran. Core thread only. */
        private var fed: DocsFontFeed.Report? = null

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

        /** A blank document. */
        suspend fun create(): DocsEngine = onCore {
            feedFontsOnce()
            adopt(perform(CREATE))
        }

        /** Opens file bytes. [name] (1 to 240 UTF-8 bytes, no slashes) picks the format by its
         *  extension; [password] opens a password-protected Word document. */
        suspend fun open(name: String, file: ByteArray, password: String? = null): DocsEngine {
            val encoded = name.toByteArray()
            val secret = password.orEmpty().toByteArray()
            if (encoded.isEmpty() || encoded.size > 240) throw BridgeException(INVALID, "invalid", "Use a file name of 1 to 240 bytes.")
            if (secret.size > 1020) throw BridgeException(INVALID, "invalid", "Use a password of at most 1020 bytes.")
            val packet = ByteArray(4 + encoded.size + secret.size + file.size)
            packet[0] = (encoded.size and 0xFF).toByte()
            packet[1] = (encoded.size shr 8).toByte()
            encoded.copyInto(packet, 2)
            packet[2 + encoded.size] = (secret.size and 0xFF).toByte()
            packet[3 + encoded.size] = (secret.size shr 8).toByte()
            secret.copyInto(packet, 4 + encoded.size)
            file.copyInto(packet, 4 + encoded.size + secret.size)
            return onCore {
                feedFontsOnce()
                adopt(perform(OPEN, input = packet))
            }
        }

        /** Adds a font file's faces (TTF, OTF, TTC; at most 64 MiB, 192 MiB in all) for the rest
         *  of the process, and returns how many were new. Open documents lay out again. */
        suspend fun addFont(file: ByteArray): Int = onCore { addFontHere(file) }

        suspend fun version(): Output = onCore { perform(VERSION).output() }

        /** A sessionless action (`WD_PARSE_MARKDOWN`, `WD_DRAFT_TEXT`) with its raw input, for the replay. */
        internal suspend fun raw(action: Int, input: ByteArray): Output = onCore { perform(action, input = input).output() }

        /**
         * Takes the cold start off the first open (D2 gate c): feeds the fonts, then lays out and draws
         * a small blank document once, so WordCraft's first layout, shaping and raster are warm. Call it
         * off the main thread's critical path (it suspends on the core thread); failures are ignored.
         */
        suspend fun warmUp() {
            val engine = try { create() } catch (e: BridgeException) { return }
            try {
                engine.run("""{"id":"text.insert","params":{"text":"Senko"}}""", 1)
                engine.raster(0, 0.0, 0.0, 128.0, 64.0, 1.0)
            } catch (e: BridgeException) {
                // A warm-up that fails changes nothing.
            } finally {
                engine.close()
            }
        }

        /** The font feed's measurements, feeding first if no document did yet. */
        suspend fun fontFeed(): DocsFontFeed.Report = onCore { feedFontsOnce() }

        /** Feeds the host's fonts the first time it runs in the process; core thread only. */
        private fun feedFontsOnce(): DocsFontFeed.Report {
            check(isOnCoreThread) { "the font feed runs on the Docs core thread" }
            fed?.let { return it }
            // The feed records its own failures and never throws; this guard covers anything around
            // it, so a failure is reported once and never fails, or repeats on, each open.
            // The user's languages first: they pick CJK faces and mark typed text (Senko patch 0003).
            val languages = android.os.LocaleList.getDefault().let { list -> (0 until minOf(list.size(), 32)).map { list[it].toLanguageTag() } }
            try {
                perform(SET_LANGUAGES, input = JSONArray(languages).toString().toByteArray())
            } catch (e: BridgeException) {
                Log.w(TAG, "WD_SET_LANGUAGES failed: ${e.code}")
            }
            val report = try {
                DocsFontFeed.feed(cjk = languages.any(DocsFontFeed::isCjkLanguage), add = ::addFontHere)
            } catch (t: Throwable) {
                DocsFontFeed.Report(0, 0, 0, 0, 0, listOf("feed: ${t.javaClass.simpleName}"), 0.0, 0)
            }
            fed = report
            Log.i(TAG, "Font feed: ${report.summary}")
            if (report.refused.isNotEmpty()) Log.w(TAG, "Font feed refused ${report.refused.size} files over the caps: ${report.refused}")
            return report
        }

        private fun addFontHere(file: ByteArray): Int = try {
            JSONObject(perform(ADD_FONT, input = file).bytes.toString(Charsets.UTF_8)).getInt("faces")
        } catch (e: org.json.JSONException) {
            throw BridgeException(ENGINE, "engine", "Invalid font answer.")
        }

        /** Wraps a session the core just made, from its `{warnings, encrypted}` answer. If anything
         *  fails before the engine exists, the session is closed again, so it never strands a slot. */
        private fun adopt(made: DocsNativeResult): DocsEngine = try {
            val (warnings, encrypted) = decodeOpened(made.bytes)
            DocsEngine(made.session, warnings, encrypted)
        } catch (t: Throwable) {
            closeSession(Slot(made.session))
            throw t
        }

        /** `WD_CREATE`/`WD_OPEN`'s answer, read as strictly as iOS's: `warnings` an array of strings
         *  and `encrypted` a boolean, or `engine` ("Invalid open metadata."). */
        internal fun decodeOpened(bytes: ByteArray): Pair<List<String>, Boolean> {
            val invalid = { BridgeException(ENGINE, "engine", "Invalid open metadata.") }
            val opened = try {
                JSONObject(bytes.toString(Charsets.UTF_8))
            } catch (e: org.json.JSONException) {
                throw invalid()
            }
            val list = opened.opt("warnings") as? JSONArray ?: throw invalid()
            val warnings = List(list.length()) { list.opt(it) as? String ?: throw invalid() }
            val encrypted = opened.opt("encrypted") as? Boolean ?: throw invalid()
            return warnings to encrypted
        }

        private fun strings(array: JSONArray): List<String> = List(array.length()) { array.getString(it) }

        /** Splits an answer that starts with a u32 little-endian metadata length and the metadata
         *  JSON, then the payload (`WD_SAVE_AS`, a raster `WD_PAGE`). */
        private fun split(bytes: ByteArray, what: String): Pair<String, ByteArray> {
            if (bytes.size < 4) throw BridgeException(ENGINE, "engine", "Incomplete $what.")
            val length = (bytes[0].toInt() and 0xFF) or ((bytes[1].toInt() and 0xFF) shl 8) or
                ((bytes[2].toInt() and 0xFF) shl 16) or ((bytes[3].toInt() and 0xFF) shl 24)
            if (length < 0 || length > bytes.size - 4) throw BridgeException(ENGINE, "engine", "Invalid $what metadata.")
            return String(bytes, 4, length, Charsets.UTF_8) to bytes.copyOfRange(4 + length, bytes.size)
        }

        private fun track(reclaim: Reclaim) {
            check(isOnCoreThread) { "Docs engines are made on the core thread" }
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

        /** Sends `WD_CLOSE` once per slot. A failure is logged at warning level (status and code
         *  only, never document content). */
        private fun closeSession(slot: Slot) {
            val session = slot.session
            if (session == 0L) return
            slot.session = 0
            try {
                perform(CLOSE, session)
            } catch (e: BridgeException) {
                Log.w(TAG, "WD_CLOSE failed: status ${e.status}, code ${e.code}")
            } catch (e: RuntimeException) {
                Log.w(TAG, "WD_CLOSE failed: ${e.javaClass.simpleName}")
            }
        }

        private fun DocsNativeResult.output() = Output(bytes, revision)

        /** The only caller of `wd_call`. Throws [BridgeException] unless the call succeeded. */
        private fun perform(action: Int, id: Long = 0, revision: Long = 0, input: ByteArray? = null): DocsNativeResult {
            check(isOnCoreThread) { "wd_call must run on the Docs core thread, never ${Thread.currentThread().name}" }
            val r = DocsNative.call(action, id, revision, input)
                ?: throw BridgeException(PANIC, "", "The native call for action $action failed in the JVM.")
            if (r.status != OK) {
                val info = runCatching { JSONObject(r.bytes.toString(Charsets.UTF_8)) }.getOrNull()
                val ids = info?.optJSONArray("ids")?.let { a -> List(a.length()) { a.optString(it) } }.orEmpty()
                throw BridgeException(r.status, info?.optString("code").orEmpty(), info?.optString("message").orEmpty(), ids)
            }
            return r
        }
    }
}
