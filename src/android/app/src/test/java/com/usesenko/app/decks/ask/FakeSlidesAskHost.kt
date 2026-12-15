package com.usesenko.app.decks.ask

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.decks.AskHold
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import org.json.JSONArray
import org.json.JSONObject

/** Every tool result the model got back, in order (Photos' and Videos' Ask tests use it). */
internal fun ScriptedEditorTurns.results(): List<String> =
    requests.flatMap { messages -> messages.last().contentParts.filterIsInstance<AgentContentPart.ToolResult>().map { it.content } }

/**
 * A Slides editor for Ask Senko's JVM tests: slides of shapes, a revision and version, the undo steps (each keeps the
 * slides from before it, so Undo really takes a step back), and the engine's mark/squash rules (the Rust tests pin the
 * real ones; plan rulings 1–2). [outside] is another writer's edit; [staleNext] makes the next edits find another writer
 * got there first; [outsideBeforeSquash] edits just before the squash. [closing] is DeckModel.back() closing the deck.
 * Like ModelSlidesAskHost, it is pinned to its card's deck: once [deckID] is another deck, every engine step refuses.
 * [own] is that deck's id.
 */
class FakeSlidesAskHost(private val own: String = "") : SlidesAskHost {
    override var deckName = "Budget"
    override var deckID: String? = own
    override var closing = false
    val slides = mutableListOf(mutableListOf<JSONObject>())
    var current = 0
    var selected = listOf<Long>()
    override var revision = 1L
        private set
    var version = "v1"
        private set
    /** The undo steps, oldest first: each step's label and the slides before it. */
    private val history = mutableListOf<Pair<String, List<List<JSONObject>>>>()
    val undoLabels: List<String> get() = history.map { it.first }
    var markDepth: Int? = null
    override var busy = false
    /** The hold and its owner token: DeckModel's own [AskHold]. */
    val lock = AskHold()
    val holding: Boolean get() = lock.holding
    /** Who holds the deck (DeckModel.askHold's owner). */
    val holder: Any? get() = lock.holder
    /** Another writer's step lands right after the next slide read, before the host gets its answer. */
    var outsideAfterRead: String? = null
    /** The next squash fails, changing nothing (an engine error, not a moved deck). */
    var failSquash = false
    /** Every edit suspends this long between its start and its end (SlidesEditorHostTest's parallel calls). */
    var editDelayMs = 0L
    /** "edit>" and "edit<" with the batch's first text, in the order edits started and ended. */
    val editLog = mutableListOf<String>()
    var staleNext = 0
    var editCalls = 0
    var squashes = 0
    var outsideBeforeSquash: String? = null
    /** Another writer's step that lands on the worker before the card's Undo runs, unseen by the guard (review I2). */
    var outsideBeforeUndo: String? = null
    /** The squash waits for this (review I3: Back must wait for the squash). */
    var squashGate: CompletableDeferred<Unit>? = null
    /** The next edit's answer is `{revision}` only, as askAgentEdit's when the read after the commit failed (re-review N1). */
    var answerWithoutVersion = false
    /** The engine enables edit.undo (DeckModel.enabledCommands). */
    var undoEnabled = true
    var failRead = false
    /** The engine refuses the next picture import (after the picture was made). */
    var failInsert = false
    /** This many picture imports find another writer got there first ("Chat N"), as [staleNext] does for edits. */
    var staleInserts = 0
    /** Another writer's step lands right after the next import, on the worker, before the import's answer comes back. */
    var outsideAfterInsert: String? = null
    /** The next import lands (a step) without adding a picture. */
    var insertTakesNothing = false
    var goCalls = 0
    /** This many slide.go steps find another writer got there first ("Chat N"). */
    var staleGo = 0
    private var outsideCount = 0
    val pictures = mutableListOf<ByteArray>()
    private var nextId = 100L

    override val canUndo: Boolean get() = undoEnabled && history.isNotEmpty()

    /** DeckModel.askStep's check: the open deck is still the card's. */
    private fun pinned() = check(deckID == own) { "Another presentation is open." }
    override val state: JSONObject
        get() = JSONObject().put("revision", revision)
            .put("document", JSONObject().put("slides", JSONArray(slides.indices.map { JSONObject().put("index", it) }))
                .put("selection", JSONObject().put("slide", current).put("shapes", JSONArray(selected)))
                .put("slideSize", JSONArray(listOf(960, 540))))
            .put("slide", JSONObject().put("shapes", JSONArray(slides.getOrNull(current).orEmpty())))

    private fun copy(): List<List<JSONObject>> = slides.map { it.toList() }

    private fun restore(before: List<List<JSONObject>>) {
        slides.clear()
        before.forEach { slides += it.toMutableList() }
        current = current.coerceAtMost(slides.lastIndex)
    }

    /** A new revision; with [label], an undo step that takes the deck back to [before]. */
    private fun bump(label: String?, before: List<List<JSONObject>> = copy()) {
        if (label != null) history += label to before
        revision++
        version = "v$revision"
    }

    fun box(text: String): JSONObject = JSONObject().put("id", nextId++).put("name", "Text Box ${nextId - 100}").put("kind", "text")
        .put("text", text).put("box", JSONArray(listOf(40, 40, 300, 50))).also { slides[current] += it }

    /** Another writer (the chat's senko-slides) adds a box. */
    fun outside(text: String) { val before = copy(); box(text); bump("Text Box", before) }

    fun texts(): List<String> = slides.flatten().map { it.optString("text") }.filter { it.isNotEmpty() }

    /** DeckModel.askHold: refused while another task runs or while the deck closes. */
    override fun hold(owner: Any): Boolean {
        if (busy || closing || !lock.take(owner)) return false
        busy = true
        return true
    }

    /** DeckModel.askRelease: only the holder's release counts. */
    override fun release(owner: Any) {
        if (lock.release(owner)) busy = false
    }

    override suspend fun inspect(): JSONObject = pinned().let { JSONObject() }.put("revision", revision).put("version", version)
        .put("document", JSONObject().put("document", JSONObject()
            .put("slides", JSONArray(slides.indices.map {
                JSONObject().put("index", it).put("id", 1000 + it).put("layout", "Title and Content").put("title", "Slide ${it + 1}")
                    .put("shapes", slides[it].size).put("notes", "")
            }))
            .put("selection", JSONObject().put("slide", current))))

    override suspend fun readSlide(index: Int): JSONObject {
        pinned()
        check(!failRead) { "closed" }
        return JSONObject().put("index", index).put("id", 1000 + index).put("title", "Slide ${index + 1}").put("shapes", JSONArray(slides[index]))
            .also { afterRead() }
    }

    /** [readSlide] and the revision and version in one call, as DeckModel's one worker block. */
    override suspend fun readSlideAt(index: Int): SlidesAskHost.SlideRead {
        pinned()
        check(!failRead) { "closed" }
        val slide = JSONObject().put("index", index).put("id", 1000 + index).put("title", "Slide ${index + 1}").put("shapes", JSONArray(slides[index]))
        return SlidesAskHost.SlideRead(slide, revision, version).also { afterRead() }
    }

    private fun afterRead() { outsideAfterRead?.let { outside(it); outsideAfterRead = null } }

    override suspend fun tools(): JSONArray = pinned().let { JSONArray() }.put(JSONObject().put("id", "shape.fill").put("label", "Shape Fill").put("params", "{id?, color}").put("enabled", true))
            // A refused command whose label matches "shape": tools never offers it (plan ruling 6).
            .put(JSONObject().put("id", "edit.paste").put("label", "Paste Shape").put("params", "{}").put("enabled", true))

    override suspend fun edit(revision: Long, version: String, ops: JSONArray): JSONObject {
        pinned()
        editCalls++
        val label = ops.optJSONObject(0)?.optJSONObject("params")?.optString("text").orEmpty()
        editLog += "edit>$label"
        if (editDelayMs > 0) delay(editDelayMs)
        editLog += "edit<$label"
        if (staleNext > 0) { staleNext--; outside("Chat $editCalls") }
        require(revision == this.revision && version == this.version) { "stale_revision: Presentation changed. Inspect again before editing." }
        val before = copy()
        var changes = false
        for (i in 0 until ops.length()) {
            val op = ops.getJSONObject(i)
            val params = op.optJSONObject("params") ?: JSONObject()
            when (op.getString("id")) {
                "insert.textBox" -> { selected = listOf(box(params.optString("text")).getLong("id")); changes = true }
                "slide.go" -> current = params.optInt("index")
                "slide.new" -> { slides += mutableListOf<JSONObject>(); current = slides.lastIndex; changes = true }
                else -> changes = true
            }
        }
        // As the engine: a batch of only slide.go moves the selection, adds no undo step, and bumps the revision.
        bump(if (changes) "Edit presentation" else null, before)
        if (answerWithoutVersion) { answerWithoutVersion = false; return JSONObject().put("revision", this.revision) }
        return inspect()
    }

    /**
     * slide.go through askAgentEdit: checked like an edit, a new revision with no undo step; answers as an edit does
     * ([answerWithoutVersion] included). [staleGo] lands another writer's step ("Chat N") before the check.
     */
    override suspend fun goToSlide(index: Int, revision: Long, version: String): JSONObject {
        pinned()
        goCalls++
        if (staleGo > 0) { staleGo--; outside("Chat ${++outsideCount}") }
        require(revision == this.revision && version == this.version) { "stale_revision: Presentation changed. Inspect again before editing." }
        current = index
        bump(null)
        if (answerWithoutVersion) { answerWithoutVersion = false; return JSONObject().put("revision", this.revision) }
        return inspect()
    }

    override suspend fun insertPicture(bytes: ByteArray, name: String, revision: Long, version: String): SlidesAskHost.PictureImport {
        pinned()
        if (staleInserts > 0) { staleInserts--; outside("Chat ${++outsideCount}") }
        require(revision == this.revision && version == this.version) { "stale_revision: Presentation changed. Inspect again before editing." }
        check(!failInsert) { "Could not import the picture." }
        val ids = slides[current].map { it.optLong("id") }.toSet()
        val before = copy()
        if (insertTakesNothing) {
            insertTakesNothing = false
        } else {
            pictures += bytes
            val shape = JSONObject().put("id", nextId++).put("name", name).put("kind", "picture").put("box", JSONArray(listOf(240, 135, 480, 270)))
            slides[current] += shape
            selected = listOf(shape.getLong("id"))
        }
        bump("Insert Picture", before)
        val committed = state
        outsideAfterInsert?.let { outside(it); outsideAfterInsert = null }
        return SlidesAskHost.PictureImport(ids, committed)
    }

    override suspend fun mark(): Long { pinned(); markDepth = history.size; return revision }

    /** The engine's squash: every step since the mark becomes one "Senko edit" step holding the deck from before them. */
    override suspend fun squash(revision: Long): Pair<Boolean, Long> {
        squashGate?.await()
        pinned()
        squashes++
        outsideBeforeSquash?.let { outside(it); outsideBeforeSquash = null }
        if (failSquash) { failSquash = false; error("The squash failed.") }
        val depth = markDepth ?: error("Mark the history before squashing it.")
        check(revision == this.revision) { "Presentation changed. Refresh before applying this edit." }
        markDepth = null
        if (history.size == depth) return false to this.revision
        val before = history[depth].second
        while (history.size > depth) history.removeAt(history.lastIndex)
        bump("Senko edit", before)
        return true to this.revision
    }

    /** Runs when the editor refreshes; a Stop from it ends the step as askStep's cancelled worker call does. */
    var onRefresh: (() -> Unit)? = null

    override suspend fun refresh() {
        pinned()
        onRefresh?.invoke()
        currentCoroutineContext().ensureActive()
    }

    /** The deck's Undo at [expected], as the engine runs it: refused when busy or when the deck is past [expected]. */
    override suspend fun undo(expected: Long): Boolean {
        if (busy || deckID != own) return false
        outsideBeforeUndo?.let { outside(it); outsideBeforeUndo = null }
        if (expected != revision) return false
        if (history.isNotEmpty()) {
            restore(history.removeAt(history.lastIndex).second)
            bump(null)
        }
        return true
    }
}
