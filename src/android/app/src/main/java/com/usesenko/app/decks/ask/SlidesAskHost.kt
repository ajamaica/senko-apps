package com.usesenko.app.decks.ask

import com.usesenko.app.decks.DeckModel
import org.json.JSONArray
import org.json.JSONObject

/**
 * What Ask Senko needs from the Slides editor: [ModelSlidesAskHost] in the app, a fake in the JVM tests. The plain members
 * are main-thread; the suspend ones run the engine on the editor's worker (DeckModel.askStep).
 */
interface SlidesAskHost {
    val deckName: String
    /** The open deck's project id (DeckModel.project); null when none is open. A card only sends on its own deck. */
    val deckID: String?
    /** DeckModel.back() is closing the deck: no request may start or take it (review I2). */
    val closing: Boolean
    /** The editor's state (DeckModel.state): revision, document (slides, selection, slideSize), slide (shapes). */
    val state: JSONObject
    val revision: Long
    val canUndo: Boolean
    val busy: Boolean
    /**
     * [owner] holds the deck for a request (plan ruling 4); false while another task runs or while the deck closes. Only
     * [owner]'s [release] lets it go: a late release from an older card or host can't free a newer hold.
     */
    fun hold(owner: Any): Boolean
    fun release(owner: Any)
    /** agentRead "inspect": `{revision, version, document: <the editor's state>}`. */
    suspend fun inspect(): JSONObject
    /** agentRead's `slide.inspect` for slide [index] (0 for the first). */
    suspend fun readSlide(index: Int): JSONObject
    /**
     * [readSlide] and the deck's revision and version, read in one worker call: no other writer's step can land between
     * them, so the revision is the one the slide was read at (SlidesEditorHost's edits go out at it).
     */
    suspend fun readSlideAt(index: Int): SlideRead
    /** agentRead "tools" (SD_COMMANDS). */
    suspend fun tools(): JSONArray
    /**
     * agentEdit at [revision] and [version]; its answer carries the revision and version right after the commit, read in
     * the same worker call. Throws IllegalArgumentException("stale_revision: …") when the deck moved on.
     */
    suspend fun edit(revision: Long, version: String, ops: JSONArray): JSONObject
    /**
     * `slide.go` to slide [index] (0 for the first) as an [edit] at [revision] and [version]: refused stale the same way, and
     * answered the same way (the revision and version right after it). It adds no undo step but bumps the revision.
     */
    suspend fun goToSlide(index: Int, revision: Long, version: String): JSONObject
    /**
     * The user's own picture import (insert.picture) with these bytes, at the [revision] and [version] Senko last read;
     * throws IllegalArgumentException("stale_revision: …") when the deck moved on. Answers from the import's own worker
     * call: the current slide's shape ids before it and the state SD_COMMIT answered.
     */
    suspend fun insertPicture(bytes: ByteArray, name: String, revision: Long, version: String): PictureImport
    /** SD_HISTORY_MARK; returns the deck's revision at the mark. */
    suspend fun mark(): Long
    /**
     * SD_HISTORY_SQUASH at [revision]: whether steps were merged, and the revision from the squash's own reply. Throws,
     * changing nothing, when the deck moved past [revision].
     */
    suspend fun squash(revision: Long): Pair<Boolean, Long>
    /** The editor shows the deck as it is now (after a refusal). */
    suspend fun refresh()
    /**
     * The deck's own Undo (one step) at [expected], the revision the card's guard saw: the engine refuses it when anything
     * landed since (review I2). True when it ran without an error; false when busy, refused or failed.
     */
    suspend fun undo(expected: Long): Boolean

    /** [readSlideAt]'s answer: the slide's `slide.inspect` and the deck's revision and version at that read. */
    data class SlideRead(val slide: JSONObject, val revision: Long, val version: String)

    /** A picture import's own answer: the current slide's shape ids just before it, and the committed state (revision, slide). */
    data class PictureImport(val before: Set<Long>, val state: JSONObject)
}

/**
 * [SlidesAskHost] over the Slides editor's model, pinned to the deck [id] the card belongs to (review I1; iOS passes its
 * projectID to every worker call): every step refuses, changing nothing, once another deck is open in the editor.
 */
class ModelSlidesAskHost(private val model: DeckModel, private val id: String) : SlidesAskHost {
    override val deckName: String get() = model.title
    override val deckID: String? get() = model.project?.id
    override val closing: Boolean get() = model.closing
    override val state: JSONObject get() = model.state
    override val revision: Long get() = model.state.optLong("revision")
    override val canUndo: Boolean get() = "edit.undo" in model.enabledCommands
    override val busy: Boolean get() = model.busy
    /** The owner of this adapter's latest hold; every step goes out as it (DeckModel.askStep refuses any other's). */
    private var owner: Any = this
    override fun hold(owner: Any) = model.askHold(owner).also { if (it) this.owner = owner }
    override fun release(owner: Any) = model.askRelease(owner)
    // Reads take the deck by id and never need the hold (phase 3: the lock waits for Senko's first change).
    override suspend fun inspect(): JSONObject = model.askRead { agentRead(id, "inspect") as JSONObject }
    override suspend fun readSlide(index: Int): JSONObject =
        model.askRead { agentRead(id, "query", "slide.inspect", JSONObject().put("index", index)) as JSONObject }
    override suspend fun readSlideAt(index: Int): SlidesAskHost.SlideRead = model.askRead {
        val slide = agentRead(id, "query", "slide.inspect", JSONObject().put("index", index)) as JSONObject
        val head = agentRead(id, "inspect") as JSONObject
        SlidesAskHost.SlideRead(slide, head.optLong("revision"), head.optString("version"))
    }
    override suspend fun tools(): JSONArray = model.askRead { agentRead(id, "tools") as JSONArray }
    override suspend fun edit(revision: Long, version: String, ops: JSONArray): JSONObject =
        model.askStep(id, owner) { askAgentEdit(id, revision, version, ops) }
    override suspend fun goToSlide(index: Int, revision: Long, version: String): JSONObject = model.askStep(id, owner) {
        askAgentEdit(id, revision, version, JSONArray().put(JSONObject().put("id", "slide.go").put("params", JSONObject().put("index", index))))
    }
    override suspend fun insertPicture(bytes: ByteArray, name: String, revision: Long, version: String): SlidesAskHost.PictureImport =
        model.askStep(id, owner) { askImport(bytes, name, revision, version).let { (before, state) -> SlidesAskHost.PictureImport(before, state) } }
    override suspend fun mark(): Long = model.askStep(id, owner) { historyMark() }
    override suspend fun squash(revision: Long): Pair<Boolean, Long> = model.askStep(id, owner) { historySquashResult(revision) }
    override suspend fun refresh() = model.askStep(id, owner) { askRefresh() }
    override suspend fun undo(expected: Long): Boolean = model.askUndo(id, expected)
}
