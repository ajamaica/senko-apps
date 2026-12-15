package com.usesenko.app.office.docs.ask

import com.usesenko.app.office.core.DocsCoreException
import com.usesenko.app.office.core.DocsCoreSession
import com.usesenko.app.office.core.DocsOpenDocument
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.yield
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * The Docs editor for [DocsEditorHost]'s JVM tests: WordCraft's document as a list of paragraphs with positional ids
 * (`"index-hash"`, as WordCraft's: any change to a block changes its id), its undo history, the history mark, squash and
 * unmark (Task 1's rules: a squash needs the mark and the current revision), the editor lock (owner token) and the
 * autosave hold. The user's own edits and Undo go through [userTypes] and [userUndo], which the lock refuses, as the
 * editor's do. [model] is the editor's own `senko-docs` surface (OfficeEditorModel's coreSession): its writes are refused
 * busy while the document is held and raise the "Updated by Senko" banner otherwise.
 */
class FakeDocsAskHost(override var file: File, paragraphs: List<String> = listOf("One", "Two", "Three")) : DocsAskHost {
    var text = paragraphs.toMutableList()
        private set
    override var title: String = file.nameWithoutExtension
    var open = true
    override val isOpen: Boolean get() = open
    override var revision = 1L
        private set
    override var reloads = 0L
        private set
    /** The document before each undo step, oldest first. */
    private val undoStack = mutableListOf<List<String>>()
    val undoDepth: Int get() = undoStack.size
    override val canUndo: Boolean get() = undoStack.isNotEmpty()

    /** The holder, weakly, as OfficeEditorModel keeps it (a host that went away leaves an orphaned hold). */
    private var holderRef: java.lang.ref.WeakReference<Any>? = null
    val holder: Any? get() = holderRef?.get()
    /** Held, by a live holder or an orphaned one. */
    var held: Boolean = false
        private set
    /** Held by a holder that has gone away (what OfficeEditorModel.releaseOrphanedAsk lets go). */
    val orphaned: Boolean get() = held && holder == null
    override val acceptsInput: Boolean get() = open && !held
    var holds = 0
        private set
    var releases = 0
        private set
    /** The file was written: by Senko's step (`written`) or the editor's save after a release. */
    var saves = 0
        private set
    /** What the file holds now. */
    var onDisk: String = text.joinToString("\n")
        private set
    /** Writes Senko's steps made through a `write` of their own (a routed senko-docs command's). */
    var routedWrites = 0
        private set
    /** Unsaved changes the next save writes (the user's typing, a squash). */
    private var dirty = false

    // The file changed outside Senko.
    override var fileChangedOutside = false
    var outsideVersion: List<String>? = null
    private var outsideCheckPending = false
    var outsideChecks = 0
        private set

    /** The banner the editor's own senko-docs writes raise ("Updated by Senko"). */
    var bannerRaised = false
        private set

    private var markAt: Int? = null
    val marked: Boolean get() = markAt != null
    /** Squashes are refused (stale), as when a prepared edit is pending. */
    var failSquash = false
    /** Runs inside each of Senko's steps, before it lands (a test acts while Senko works). */
    var beforeStep: (suspend () -> Unit)? = null
    var stepGate: CompletableDeferred<Unit>? = null

    var cursor: Int? = 0
    var selected: DocsAskSelection? = null

    // Ids

    fun id(index: Int): String = "${index + 1}-${Integer.toHexString(text[index].hashCode() and 0xffffff)}"
    val ids: List<String> get() = text.indices.map(::id)

    // The user

    /** The user types [more] at the end of block [block]: false (nothing changes) while Senko holds the document. */
    fun userTypes(block: Int, more: String): Boolean {
        if (!acceptsInput) return false
        step { text[block] = text[block] + more }
        dirty = true
        return true
    }

    /** The editor's own Undo (the toolbar, a shortcut, `edit.undo`): refused while held (ruling R3). */
    fun userUndo(): Boolean {
        if (!acceptsInput || undoStack.isEmpty()) return false
        text = undoStack.removeAt(undoStack.lastIndex).toMutableList()
        revision++
        dirty = true
        return true
    }

    /** The editor opens the file again (an outside change, Use the File's Version), as DocsCanvasSession.reload: a new
     *  document with no history, its revision back at 1. */
    fun reload(paragraphs: List<String>) {
        text = paragraphs.toMutableList()
        undoStack.clear()
        revision = 1
        reloads++
        dirty = false
        onDisk = text.joinToString("\n")
    }

    /** Another app wrote the file. */
    fun changeOutside(paragraphs: List<String>) {
        outsideVersion = paragraphs
        fileChangedOutside = true
    }

    private fun step(change: () -> Unit) {
        undoStack += text.toList()
        change()
        revision++
    }

    private fun requireOwner(owner: Any) {
        if (holder !== owner) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
    }

    // DocsAskHost

    override fun words(): Int = text.sumOf { DocsSelectionChip.words(it) }

    override fun hold(owner: Any): Boolean {
        if (!open || held) return false
        holderRef = java.lang.ref.WeakReference(owner)
        held = true
        holds++
        bannerRaised = false
        return true
    }

    override fun release(owner: Any) {
        if (!held || holder !== owner) return
        holderRef = null
        held = false
        releases++
        if (dirty) save()
        if (outsideCheckPending) {
            outsideCheckPending = false
            checkOutside()
        }
    }

    private fun save() {
        if (fileChangedOutside) return
        onDisk = text.joinToString("\n")
        dirty = false
        saves++
    }

    override fun outsideChangeNoticed() {
        if (held) outsideCheckPending = true else checkOutside()
    }

    /** As the editor's check: nothing unsaved, so the outside version is reloaded. */
    private fun checkOutside() {
        outsideChecks++
        val outside = outsideVersion ?: return
        if (dirty) return
        text = outside.toMutableList()
        undoStack.clear()
        revision++
        onDisk = outside.joinToString("\n")
        fileChangedOutside = false
        outsideVersion = null
    }

    override val coreSession: DocsCoreSession = ModelCore()

    override suspend fun outline(): String = JSONObject()
        .put("blocks", JSONArray().apply {
            text.forEachIndexed { i, t -> put(JSONObject().put("id", id(i)).put("type", "paragraph").put("style", if (i == 0) "Title" else "Normal").put("text", t)) }
        })
        .put("plainText", text.joinToString("\n")).toString()

    /** A read waits for this (a long step in the host's queue). */
    var readGate: CompletableDeferred<Unit>? = null

    override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String {
        readGate?.await()
        val wanted = text.indices.filter { blocks == null || id(it) in blocks }
        val content = wanted.joinToString("\n\n") { "<!-- b:${id(it)} -->\n${text[it]}" }
        return JSONObject().put("format", format).put("content", content).put("ids", JSONArray(wanted.map(::id))).toString()
    }

    override suspend fun cursorBlock(): Int? = cursor

    override suspend fun selection(): DocsAskSelection? = selected

    override suspend fun mark(owner: Any) {
        requireOwner(owner)
        markAt = undoStack.size
    }

    override suspend fun squash(owner: Any): Long {
        requireOwner(owner)
        val at = markAt ?: throw DocsCoreException("invalid", "Mark the history before squashing it.")
        if (failSquash) throw DocsCoreException("stale", "A prepared edit is pending.")
        if (undoStack.size - at > 0) {
            while (undoStack.size > at + 1) undoStack.removeAt(undoStack.lastIndex)
            revision++
            dirty = true
        }
        markAt = null
        return revision
    }

    override suspend fun unmark(owner: Any) {
        // As ModelDocsAskHost: also after the hold went; not while another owner holds the document.
        if (held && holder !== owner) return
        markAt = null
    }

    override suspend fun apply(owner: Any, ops: ByteArray, write: ((ByteArray) -> Unit)?): String {
        requireOwner(owner)
        return land(JSONArray(ops.toString(Charsets.UTF_8)), write)
    }

    override suspend fun append(owner: Any, markdown: String, write: ((ByteArray) -> Unit)?): String {
        requireOwner(owner)
        val last = if (text.isEmpty()) "start" else id(text.lastIndex)
        return land(JSONArray().put(JSONObject().put("op", "insert_after").put("id", last).put("markdown", markdown)), write)
    }

    /** One batch, all or nothing, as one undo step; the file is written (atomically, the id kept) and taken as saved. */
    private suspend fun land(ops: JSONArray, write: ((ByteArray) -> Unit)?): String {
        stepGate?.await()
        beforeStep?.invoke()
        val known = ids
        val stale = (0 until ops.length()).map { ops.getJSONObject(it).optString("id") }.filter { it != "start" && it !in known }
        if (stale.isNotEmpty()) throw DocsCoreException("stale_ids", "Document changed, run `senko-docs read` again", stale)
        val entries = text.map { it as String? }.toMutableList()
        val inserted = mutableMapOf<Int, MutableList<String>>()
        for (i in 0 until ops.length()) {
            val op = ops.getJSONObject(i)
            val at = known.indexOf(op.optString("id"))
            when (op.optString("op")) {
                "replace" -> entries[at] = op.getString("markdown")
                "delete" -> entries[at] = null
                "insert_after" -> inserted.getOrPut(at) { mutableListOf() } += op.getString("markdown")
                else -> throw DocsCoreException("invalid_ops", "Unknown op.")
            }
        }
        val next = mutableListOf<String>()
        inserted[-1]?.let { next += it }
        entries.forEachIndexed { i, e ->
            if (e != null) next += e
            inserted[i]?.let { next += it }
        }
        if (next == text) return summary(emptyList())
        val bytes = next.joinToString("\n").toByteArray()
        if (write != null) {
            write(bytes)
            routedWrites++
        }
        val before = text.toList()
        step { text = next }
        onDisk = next.joinToString("\n")
        // The blocks that are new or new text; a batch that only deleted names the whole body, as WordCraft's does.
        val changedIds = text.indices.filter { text[it] !in before }.map(::id).ifEmpty { ids }
        return summary(changedIds)
    }

    private fun summary(changed: List<String>) = JSONObject().put("revision", revision).put("blocks", text.size)
        .put("plainText", text.joinToString("\n")).put("changed", JSONArray(changed)).toString()

    override suspend fun undoSenkoStep(expected: Long): Boolean {
        if (revision != expected || undoStack.isEmpty() || held) return false
        text = undoStack.removeAt(undoStack.lastIndex).toMutableList()
        revision++
        dirty = true
        return true
    }

    override suspend fun idle() = yield()

    /** OfficeEditorModel as `senko-docs` reaches it ([DocsOpenDocument]): the open document's own session. */
    val model: DocsOpenDocument = object : DocsOpenDocument {
        override fun prepareForAgent() {}
        override val coreSession: DocsCoreSession get() = this@FakeDocsAskHost.coreSession
    }

    /** The editor's coreSession: reads always; writes refused busy while held, else their own step with the banner. */
    private inner class ModelCore : DocsCoreSession {
        override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?) = this@FakeDocsAskHost.readBlocks(format, blocks, from)
        override suspend fun outline() = this@FakeDocsAskHost.outline()
        override suspend fun applyAgentEdit(ops: ByteArray, write: (ByteArray) -> Unit): String {
            if (held) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
            return land(JSONArray(ops.toString(Charsets.UTF_8)), write).also { bannerRaised = true }
        }
        override suspend fun appendAgentMarkdown(markdown: String, write: (ByteArray) -> Unit): String {
            if (held) throw DocsCoreException("busy", DocsAsk.Refusal.BUSY)
            val last = if (text.isEmpty()) "start" else id(text.lastIndex)
            return land(JSONArray().put(JSONObject().put("op", "insert_after").put("id", last).put("markdown", markdown)), write)
                .also { bannerRaised = true }
        }
        override suspend fun prepareAgentEdit(ops: ByteArray): Pair<String, ByteArray> = throw UnsupportedOperationException()
        override suspend fun commitEdit() = throw UnsupportedOperationException()
        override suspend fun cancelEdit() {}
        override suspend fun markdown() = text.joinToString("\n\n")
        override suspend fun setMarkdown(markdown: String) = throw DocsCoreException("unsupported", "open")
        override suspend fun docx() = text.joinToString("\n").toByteArray()
        override suspend fun pdf() = ByteArray(0)
        override fun close() {}
    }
}
