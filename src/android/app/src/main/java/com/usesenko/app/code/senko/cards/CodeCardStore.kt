package com.usesenko.app.code.senko.cards

import androidx.annotation.MainThread
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.usesenko.app.code.core.CodeSession
import com.usesenko.app.code.senko.CodePendingSuggestions
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * One project's cards and pending suggestions, kept in `<app data>/<project id>/cards.json` beside Phase 2's state (so
 * the project's forget removes them with it), each record under a key the host makes per tool call and tagged with its
 * chat session. Command transcripts are kept beside it (`transcripts/`, the last 50, each at most 256 KiB). A null
 * [folder] keeps everything in memory (tests). A card is drawn only from here; a row whose call isn't here is today's
 * tool row. The state is Compose state, so a card redraws when its record changes. The file is encoded and written off
 * the main thread, in order, once a burst of changes ends ([SAVE_DELAY_MS]; [flush] writes at once). It keeps the newest
 * [MAX_RECORDS] records and the hunks of the newest [MAX_HUNK_CARDS] diff cards; records in use are always kept whole.
 * [loadNow] false: the file is read by [load], off the main thread (the host's attach). Main thread. iOS twin:
 * Code/Senko/Cards/CodeCardStore.swift.
 */
@MainThread
class CodeCardStore(val folder: File?, loadNow: Boolean = true) {
    var records by mutableStateOf<Map<String, CodeCardRecord>>(emptyMap())
        private set

    /** Suggestions waiting for the person, oldest first. */
    var pending by mutableStateOf<List<CodePendingSuggestions.Pending>>(emptyList())
        private set

    /**
     * What Undo needs to take an edit back with the engine's own undo: only while the buffer Senko edited is still the
     * one open (same session object, same buffer, nothing typed since). Never kept on disk.
     */
    class LiveEdit(val session: CodeSession, val buffer: Long, val afterDigest: String)

    private val live = HashMap<String, LiveEdit>()

    /** Card keys (and the panel's message Undo) an action is running for: their buttons are off, and a second tap does nothing. */
    var busy by mutableStateOf<Set<String>>(emptySet())
        private set

    private var nextSeq = 0L
    private val url: File? get() = folder?.let { File(it, "cards.json") }
    private val transcripts: File? get() = folder?.let { File(it, "transcripts") }
    private val memoryTranscripts = HashMap<String, String>()

    @Serializable
    private data class Stored(
        val version: Int = 1,
        val records: Map<String, CodeCardRecord> = emptyMap(),
        val pending: List<CodePendingSuggestions.Pending> = emptyList(),
    )

    /** The file was read (or there is none): until then nothing is written over it. */
    private var loaded = folder == null
    private var saveAfterLoad = false

    init {
        if (loadNow) apply(read())
    }

    /** Reads `cards.json` off the main thread, once, and takes its records in under any made meanwhile. */
    suspend fun load() {
        if (loaded) return
        val stored = withContext(Dispatchers.IO) { read() }
        apply(stored)
    }

    /** The stored cards, or null (none, or unreadable: then kept aside as `cards.json.bak`, never written over). */
    private fun read(): Stored? {
        val file = url ?: return null
        if (!file.isFile) return null
        val stored = runCatching { JSON.decodeFromString(Stored.serializer(), file.readText()) }.getOrNull()
        if (stored == null) runCatching { file.copyTo(File(file.parentFile, "cards.json.bak"), overwrite = true) }
        return stored
    }

    private fun apply(stored: Stored?) {
        if (loaded) return
        loaded = true
        if (stored != null) {
            // An approval with no answer from an earlier launch never got one: it was a no.
            val earlier = stored.records.mapValues { (_, read) ->
                var record = read
                if (record.approval != null && record.approval.decision == null) record = record.copy(approval = record.approval.copy(decision = false))
                // A card that waited for the person (or was being carried out) when the app ended does nothing now: it
                // shows Check again, which builds it from what is true now (CodeActionCards.refresh).
                val action = record.action
                if (action != null && (action.state == CodeActionCard.State.READY || action.state == CodeActionCard.State.WORKING)) {
                    record = record.copy(action = action.copy(state = CodeActionCard.State.RESTORED))
                }
                record
            }
            var seq = (earlier.values.mapNotNull { it.seq }.maxOrNull() ?: -1) + 1
            // Records made before the file was read come after the stored ones, in their order.
            val made = records.entries.sortedBy { it.value.seq ?: 0 }.associate { (key, record) -> key to record.copy(seq = seq++) }
            records = earlier + made
            pending = stored.pending + pending.filter { mine -> stored.pending.none { it.id == mine.id } }
            nextSeq = seq
        }
        if (saveAfterLoad) save()
    }

    // Records

    fun record(key: String): CodeCardRecord? = records[key]

    /** Changes the record under card key [key] (made if missing, tagged with [sessionId] when given) and saves. */
    fun update(key: String, sessionId: String?, change: (CodeCardRecord) -> CodeCardRecord) {
        var record = records[key] ?: CodeCardRecord()
        if (sessionId != null) record = record.copy(sessionId = sessionId)
        record = change(record)
        records = if (record.isEmpty && record.providerId == null) records - key else records + (key to record)
        save()
    }

    // Keys

    /**
     * A new card key for one tool call the host is about to run ([providerId]: the row's tool-use id; [family]: its tool
     * name). Every call the host sees gets one, cards or not, so rows find their call by rank.
     */
    fun mint(providerId: String, family: String, sessionId: String?): String {
        val key = UUID.randomUUID().toString()
        records = records + (key to CodeCardRecord(sessionId = sessionId, providerId = providerId, family = family, seq = nextSeq++))
        save()
        return key
    }

    /** The card keys of calls with this provider id, oldest first. */
    fun keys(providerId: String): List<String> =
        records.filter { it.value.providerId == providerId }.entries.sortedBy { it.value.seq ?: 0 }.map { it.key }

    /** The newest call's record with this provider id. */
    fun latest(providerId: String): CodeCardRecord? = keys(providerId).lastOrNull()?.let { records[it] }

    /** The key of the call a row names: provider id and tool name, [rank] calls back from the newest. */
    fun key(providerId: String, family: String, rank: Int): String? {
        val keys = keys(providerId).filter { records[it]?.family == family }
        if (rank < 0 || rank >= keys.size) return null
        return keys[keys.size - 1 - rank]
    }

    // Work in progress

    /** Starts work on [id]; false when work on it already runs (the caller does nothing). Synchronous: the guard holds before any wait. */
    fun begin(id: String): Boolean {
        if (id in busy) return false
        busy = busy + id
        return true
    }

    fun end(id: String) {
        busy = busy - id
    }

    /**
     * Drops the entries of chats other than [keeping] (the project's one chat; a deleted chat's cards go). Entries with no
     * session stay. A record tagged with a draft chat id ([isDraft]) is the same chat once [resolve] maps the draft to
     * [keeping] (the conversation was saved under a new id): it is re-tagged and kept, never dropped. A draft that resolves
     * to nothing yet (its alias is gone, after a relaunch) stays too, since it can't be told apart. Null [keeping] (none
     * found, or the lookup failed): nothing is dropped.
     */
    fun prune(keeping: String?, isDraft: (String) -> Boolean = { false }, resolve: (String) -> String = { it }) {
        val sessionId = keeping ?: return
        val kept = LinkedHashMap<String, CodeCardRecord>()
        for ((key, record) in records) {
            val tag = record.sessionId
            when {
                tag == null || tag == sessionId -> kept[key] = record
                isDraft(tag) -> {
                    val resolved = resolve(tag)
                    if (resolved == sessionId) kept[key] = record.copy(sessionId = sessionId)
                    else if (isDraft(resolved)) kept[key] = record
                }
            }
        }
        if (kept == records) return
        records = kept
        pending = pending.filter { kept[it.cardId] != null }
        save()
    }

    /** The conversation tagged [from] (a draft) was saved as [to]: its records carry [to] from now on. */
    fun retag(from: String, to: String) {
        if (from == to || records.values.none { it.sessionId == from }) return
        records = records.mapValues { (_, record) -> if (record.sessionId == from) record.copy(sessionId = to) else record }
        save()
    }

    fun live(key: String): LiveEdit? = live[key]

    fun setLive(key: String, edit: LiveEdit?) {
        if (edit == null) live.remove(key) else live[key] = edit
    }

    // Pending

    fun replacePending(list: List<CodePendingSuggestions.Pending>) {
        pending = list
        save()
    }

    // Transcripts

    /** Keeps [text] (its last 256 KiB) as transcript [id]; the oldest go past 50. */
    fun saveTranscript(id: String, text: String) {
        val capped = capped(text)
        val folder = transcripts ?: run { memoryTranscripts[id] = capped; return }
        enqueue {
            runCatching {
                folder.mkdirs()
                atomicWrite(File(folder, "$id.txt"), capped)
                val files = folder.listFiles()?.filter { it.name.endsWith(".txt") }.orEmpty()
                if (files.size > MAX_TRANSCRIPTS) files.sortedBy { it.lastModified() }.take(files.size - MAX_TRANSCRIPTS).forEach { it.delete() }
            }
        }
        memoryTranscripts[id] = capped
    }

    /** A transcript, from memory while this store made it, else from the file. */
    fun transcript(id: String): String? = memoryTranscripts[id]
        ?: transcripts?.let { File(it, "$id.txt") }?.takeIf { it.isFile }?.let { runCatching { it.readText() }.getOrNull() }

    // Saving

    private fun save() {
        if (url == null) return
        if (!loaded) { saveAfterLoad = true; return }
        trim()
        // The maps are immutable snapshots: encoding them on the writer thread is safe.
        latest.set(Stored(records = records, pending = pending))
        if (scheduled.compareAndSet(false, true)) {
            runCatching { writer.schedule({ writeLatest() }, SAVE_DELAY_MS, TimeUnit.MILLISECONDS) }.onFailure { scheduled.set(false) }
        }
    }

    /** On the writer thread: the newest snapshot, encoded and written. */
    private fun writeLatest() {
        scheduled.set(false)
        val snapshot = latest.getAndSet(null) ?: return
        val file = url ?: return
        encodeThreadsForTests += Thread.currentThread().name
        runCatching {
            val text = JSON.encodeToString(Stored.serializer(), snapshot)
            file.parentFile?.mkdirs()
            atomicWrite(file, text)
            writesForTests.incrementAndGet()
        }
    }

    /**
     * Keeps the newest [MAX_RECORDS] records and the hunks of the newest [MAX_HUNK_CARDS] diff cards. Records in use (an
     * approval waiting, a pending suggestion's card, a live engine Undo, work running) are kept whole. A diff card that
     * loses its hunks says so ([CodeDiffCard.detailsDropped]); its Undo is then offered only while the engine's own lasts.
     */
    private fun trim() {
        val diffs = records.count { it.value.diff?.hunks?.isNotEmpty() == true }
        if (records.size <= MAX_RECORDS && diffs <= MAX_HUNK_CARDS) return
        val inUse = HashSet<String>().apply {
            records.forEach { (key, record) -> if (record.approval != null && record.approval.decision == null) add(key) }
            records.forEach { (key, record) -> if (record.action?.state in ACTION_IN_USE) add(key) }
            pending.forEach { add(it.cardId) }
            addAll(live.keys)
            addAll(busy)
        }
        val newest = records.entries.sortedByDescending { it.value.seq ?: -1 }
        var kept: Map<String, CodeCardRecord> = records
        if (records.size > MAX_RECORDS) {
            val keep = newest.take(MAX_RECORDS).mapTo(HashSet()) { it.key } + inUse
            kept = records.filterKeys { it in keep }
        }
        val withHunks = newest.filter { it.key in kept && it.value.diff?.hunks?.isNotEmpty() == true }
        if (withHunks.size > MAX_HUNK_CARDS) {
            val keepHunks = withHunks.take(MAX_HUNK_CARDS).mapTo(HashSet()) { it.key } + inUse
            kept = kept.mapValues { (key, record) ->
                val diff = record.diff
                if (diff == null || diff.hunks.isEmpty() || key in keepHunks) record
                else record.copy(diff = diff.copy(hunks = emptyList(), detailsDropped = true))
            }
        }
        records = kept
    }

    /** Writes what changed now, and waits for it (tests, and anything that must be on disk before going on). */
    fun flush() {
        runCatching { writer.submit { writeLatest() }.get() }
    }

    /** Tests: waits for the writes queued so far. */
    fun flushForTests() = flush()

    /** Writes what changed now, without waiting (the app going to the background). */
    fun flushSoon() {
        runCatching { writer.execute { writeLatest() } }
    }

    /** The workspace closed: what changed is written, the queued writes finish, and the writer thread goes. Later changes stay in memory. */
    fun close() {
        flushSoon()
        writer.shutdown()
    }

    private fun enqueue(work: () -> Unit) {
        runCatching { writer.execute(work) }
    }

    private val latest = AtomicReference<Stored?>(null)
    private val scheduled = AtomicBoolean(false)
    private val writer = Executors.newSingleThreadScheduledExecutor { Thread(it, "Code-cards").apply { isDaemon = true } }

    /** Tests: the threads that encoded the file, and how many writes there were. */
    internal val encodeThreadsForTests: MutableSet<String> = java.util.concurrent.ConcurrentHashMap.newKeySet()
    internal val writesForTests = AtomicInteger(0)

    companion object {
        /** A burst of changes is written once, this long after the last. */
        const val SAVE_DELAY_MS = 400L
        /** Action cards kept whole whatever their age: one the person may still tap, or rebuild. */
        private val ACTION_IN_USE = setOf(CodeActionCard.State.READY, CodeActionCard.State.WORKING, CodeActionCard.State.RESTORED)
        const val MAX_RECORDS = 500
        const val MAX_HUNK_CARDS = 100
        const val MAX_TRANSCRIPTS = 50
        const val MAX_TRANSCRIPT_BYTES = 256 * 1024
        private val JSON = Json { ignoreUnknownKeys = true; encodeDefaults = true; explicitNulls = false }

        /** The last 256 KiB of [text], cut at a character. */
        fun capped(text: String): String {
            val bytes = text.toByteArray(Charsets.UTF_8)
            if (bytes.size <= MAX_TRANSCRIPT_BYTES) return text
            var start = bytes.size - MAX_TRANSCRIPT_BYTES
            // Not in the middle of a character: skip continuation bytes.
            while (start < bytes.size && (bytes[start].toInt() and 0xC0) == 0x80) start += 1
            return String(bytes, start, bytes.size - start, Charsets.UTF_8)
        }

        private fun atomicWrite(file: File, text: String) {
            val temp = File(file.parentFile, file.name + ".tmp")
            temp.writeText(text)
            if (!temp.renameTo(file)) { file.delete(); temp.renameTo(file) }
        }
    }
}
