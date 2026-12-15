package com.usesenko.app.decks.ask

import android.app.Application
import android.graphics.BitmapFactory
import androidx.annotation.MainThread
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelChip
import com.usesenko.app.ui.editor.panel.EditorPanelState
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.io.ByteArrayOutputStream
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONArray
import org.json.JSONObject

/**
 * Ask Senko in Slides on the chat engine (spec 2026-11-16 §4.4, §4.6; phase 3 plan Task 7): the open deck as a
 * [ChatEditorHost]. The chat runs the turns; this host offers `senko_slides` and `senko_image`, the prompt section, the
 * per-request note ("Slide 3 of 9" plus the chip), and runs each tool call on the deck through [SlidesAskHost]
 * ([ModelSlidesAskHost] over DeckModel in the app, a fake in the JVM tests).
 *
 * One message is one Undo step: the first mutating action (an edit batch, or a picture going onto the deck) holds the
 * deck (`DeckModel.askHold`, with this host as the owner) and sends SD_HISTORY_MARK; [endMessage] squashes everything
 * since into one "Senko edit" step (`historySquashResult`), lets the deck go and sets the panel's Undo, for every outcome.
 * Reads never mark or hold. Edits go out at the revision and version Senko last read, so a deck changed underneath is
 * refused `stale_revision` and Senko is told to read again. The panel's Undo is guarded by the squash's revision.
 *
 * Every tool call, [beginMessage] and [endMessage] runs strictly in order, one at a time (ruling R4): the chat runs a
 * turn's tool calls in parallel, so the host queues its own work on [scope]. Main thread. iOS twin:
 * Decks/Ask/SlidesEditorHost.swift.
 *
 * The chat keeps only a weak reference to its host: the editor holds this host for as long as the panel can use it. The
 * editor calls [deckChanged] whenever DeckModel publishes a new state or title, so the context line and Undo follow it.
 */
class SlidesEditorHost(
    private val deck: SlidesAskHost,
    /** The deck this host edits: its xattr project id (`user.senko.deck.id`, DeckModel.Project.id). */
    val projectID: String,
    /** Where senko_image's pictures come from (the managed senko-image path; a fake in tests). */
    private val images: SlidesImageGenerator,
    /** Runs the host's queue; DeckModel's viewModelScope (the main thread) in the app. */
    private val scope: CoroutineScope,
    private val messages: Messages = Messages(),
) : com.usesenko.app.ui.editor.panel.EditorAskHost {
    /** The deck open in [model] now; throws when none is open ([forOpenDeck] answers null instead). */
    constructor(model: DeckModel, images: SlidesImageGenerator) : this(
        ModelSlidesAskHost(model, checkNotNull(model.project) { "Open a presentation first." }.id), // l10n-ok: never shown (forOpenDeck checks first)
        model.project!!.id, images, model.viewModelScope, Messages.from(model.getApplication<Application>()),
    )

    /** The panel's and the chip's texts; the app passes them from the resources ([from]). */
    class Messages(
        val changedSince: String = "The deck changed since, so Undo is off.",
        val slideOf: (slide: Int, count: Int) -> String = { slide, count -> "Slide $slide of $count" },
        val chip: SlidesAsk.ChipText = SlidesAsk.ChipText({ "#$it" }, { name, count -> "$name +$count" }, { name, slide -> "$name · Slide $slide" }),
    ) {
        companion object {
            fun from(app: Application): Messages {
                val context = LocaleWrap.localized(app)
                return Messages(
                    changedSince = context.getString(R.string.deck_ask_undo_off),
                    slideOf = { slide, count -> context.getString(R.string.deck_slide_of, slide, count) },
                    chip = SlidesAsk.ChipText(
                        unnamed = { context.getString(R.string.deck_ask_chip_unnamed, it) },
                        more = { name, count -> context.getString(R.string.deck_ask_chip_more, name, count) },
                        slide = { name, slide -> context.getString(R.string.deck_ask_chip, name, slide) },
                    ),
                )
            }
        }
    }

    /** What the Ask Senko panel shows: context line, chip, `senkoEditing` (the lock) and Undo. */
    val state = EditorPanelState()

    /** The canvas menu's selection on the chip; its ids go into the note while the chip shows its label. */
    var selection: SlidesAsk.Selection? = null
        private set
    /** The deck's name, kept while the editor shows another deck. Read from any thread ([documentRef], [promptSection]). */
    @Volatile private var name: String = deck.deckName

    // Per message.
    /** This host holds the deck (`askHold`) for the running message. */
    override var holding = false
        private set
    /** [abandon] let this host go: it never holds a deck again (a tool that ignored Stop can't take the reopened deck). */
    override var detached = false
        private set
    /** SD_HISTORY_MARK was sent for this message. */
    private var marked = false
    /** The revision SD_HISTORY_MARK answered: a mark with no change is cleared by a no-op squash at it. */
    private var markRevision: Long? = null
    /** The deck's revision after this message's last step of Senko's: the squash's expected revision. */
    private var lastChange: Long? = null
    /** Undo steps Senko's changes added in this message (edits and picture imports; `slide.go` adds none). */
    private var steps = 0
    private val undoLanded: Boolean get() = steps > 0
    /** A picture whose import was refused stale: the retry with the same prompt, size and quality imports these bytes. */
    private var keptPicture: Pair<Triple<String, String, String>, ByteArray>? = null
    /** The previous Undo while the lock is held but nothing has landed: a stale refusal that lets the deck go puts it back. */
    private var undoBeforeHold: Pair<Long?, Boolean>? = null
    /** The host's queue: the last queued item. Each item starts after the one before has finished. */
    private var tail: Job? = null

    // Across messages.
    /** The revision and version Senko last read (or its own last change answered); edits go out at them. */
    private var seen: Pair<Long, String>? = null
    /** The deck's revision after the latest squash: the panel's Undo works while the deck is still at it. */
    var revisionAfter: Long? = null
        private set
    /**
     * The latest message's squash failed with more than one step of Senko's on the deck: the deck's Undo would take back
     * only the last one, so the panel's Undo stays off rather than claim the whole message.
     */
    private var squashFailed = false

    /** Tests: SD_HISTORY_MARK and askHold calls this host made. */
    var marks = 0
        private set
    var holds = 0
        private set

    init {
        state.onRemoveChip = { setChip(withSelection = false) }
        state.onUndo = { enqueue { undo() } }
        deckChanged()
    }

    private val showsDeck: Boolean get() = deck.deckID == projectID
    private val slideCount: Int get() = deck.state.optJSONObject("document")?.optJSONArray("slides")?.length() ?: 0
    private val currentSlide: Int get() = deck.state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0

    /**
     * The chip for the next message: the editor's selection now (canvas menu), or none (top bar, ribbon, the chip's ✕).
     * The host can't see whether the chat is answering: the caller must not call this while the chat's view model is
     * processing (`ChatViewModel.isStreaming`), or the running message's note would change under it.
     */
    @MainThread
    override fun setChip(withSelection: Boolean) {
        selection = if (withSelection && showsDeck) SlidesAsk.selection(deck.state, messages.chip) else null
        state.chip.value = selection?.let { EditorPanelChip(it.label) }
    }

    /** The editor published a new state or title: the panel's context line and Undo follow it. Main thread. */
    @MainThread
    fun deckChanged() {
        if (showsDeck) {
            val count = slideCount
            state.contextLine.value = if (count == 0) "" else messages.slideOf(currentSlide + 1, count)
            name = deck.deckName
        }
        updateUndo()
    }

    /** The panel's Undo: the deck's own Undo at [revisionAfter], which takes the latest message back (one step). */
    val canUndo: Boolean
        get() {
            val after = revisionAfter ?: return false
            return showsDeck && !holding && !squashFailed && deck.revision == after && !deck.busy && deck.canUndo
        }

    suspend fun undo() {
        val expected = revisionAfter
        if (!canUndo || expected == null) { updateUndo(); return }
        if (deck.undo(expected)) revisionAfter = null
        updateUndo()
    }

    /**
     * The editor closes while this host still holds the deck, past `DeckModel.back()`'s wait (a picture generation that
     * outlives Stop keeps the message from ending): the message's changes are squashed into their one step now, out of
     * turn, then the deck is let go, so the close goes ahead. From here the host never holds a deck again, and its own
     * late [endMessage] finds nothing to squash or release; the owner check keeps it off any later holder's deck.
     *
     * Out of turn: an edit already on the editor's worker lands after this squash's expected revision, so the squash is
     * refused and that edit stays its own step. With more than one step the panel's Undo is then off ([squashFailed]),
     * which is the safe side.
     */
    @MainThread
    override suspend fun abandon() {
        detached = true
        if (!holding) return
        withContext(NonCancellable) {
            if (marked) squash()
            holding = false
            deck.release(this@SlidesEditorHost)
            state.senkoEditing.value = false
            updateUndo()
        }
    }

    /** Waits until everything queued so far (the last [endMessage]'s squash included) has run. */
    override suspend fun settled() {
        while (true) {
            val last = tail ?: return
            last.join()
            if (last === tail) return
        }
    }

    /**
     * Runs [work] after everything queued before it has finished. A cancelled item still waits for the one before it
     * (NonCancellable), so cancelling a queued call never lets the next one overtake a running one; it then ends at once.
     */
    private fun <T> enqueue(work: suspend () -> T): Deferred<T> {
        val previous = tail
        val task = scope.async {
            withContext(NonCancellable) { previous?.join() }
            currentCoroutineContext().ensureActive()
            work()
        }
        tail = task
        return task
    }

    // ChatEditorHost

    override val documentRef: DocumentRef get() = DocumentRef("slides", projectID, name)

    override val tools: List<AgentToolDefinition> = listOf(SlidesAsk.TOOL, SlidesAsk.IMAGE_TOOL)

    override val promptSection: String get() = SlidesAsk.fill(PROMPT_TEMPLATE, mapOf("name" to name))

    /** "Presentation: Q3", "Slide 3 of 9", and the chip's objects. Said to the model, so not localized. */
    override suspend fun contextNote(): String {
        val name = name
        if (!showsDeck) return "Presentation: $name\nThe presentation isn't open." // l10n-ok: said to the model
        val count = slideCount
        val lines = mutableListOf("Presentation: $name") // l10n-ok: said to the model
        lines += if (count == 0) "The presentation has no slides." else "Slide ${currentSlide + 1} of $count" // l10n-ok: said to the model
        val selection = selection
        if (selection != null && state.chip.value?.label == selection.label) {
            val shapes = SlidesAsk.shapes(selection.ids, deck.state)
            var line = "Selected: ${selection.label}" // l10n-ok: said to the model
            if (shapes.isNotEmpty()) line += " — " + SlidesAsk.selectionList(shapes)
            lines += line
        }
        return lines.joinToString("\n")
    }

    /** In order after every call, start and end queued before it. A Stop cancels the caller and the queued call with it. */
    override suspend fun handle(name: String, argumentsJson: String): EditorHostToolResult {
        val task = enqueue { run(name, argumentsJson) }
        return try {
            task.await()
        } catch (cancelled: CancellationException) {
            task.cancel()
            throw cancelled
        }
    }

    /** Per-message state starts over, after the previous message's squash. The mark and the lock wait for the first change. */
    override fun beginMessage() {
        enqueue { resetMessage() }
    }

    /** Squashes the message's changes into one step, lets the deck go and sets the panel's Undo, for every outcome. */
    override fun endMessage(outcome: EditorMessageOutcome) {
        enqueue { withContext(NonCancellable) { finishMessage() } }
    }

    // Message lifecycle

    private fun resetMessage() {
        marked = false
        markRevision = null
        lastChange = null
        steps = 0
        keptPicture = null
    }

    private suspend fun finishMessage() {
        if (marked) squash()
        if (holding) {
            holding = false
            deck.release(this)
        }
        state.senkoEditing.value = false
        updateUndo()
    }

    /**
     * Senko's first change in this message: hold the deck (user edits wait from here until [endMessage]), then mark the
     * history. A task already running (a save, the user's command) finishes first, for at most 10 s. A refusal when the
     * deck can't be taken.
     */
    private suspend fun takeDeck(): EditorHostToolResult? {
        if (!holding) {
            if (detached) return refuse("closed", CLOSED)
            withTimeoutOrNull(10_000) { while (deck.busy && !deck.closing) delay(30) }
            if (!showsDeck || deck.closing) return refuse("closed", CLOSED)
            if (!deck.hold(this)) return refuse("busy", BUSY)
            holding = true
            holds++
            // Only the latest Senko change offers Undo; the panel collapses while Senko edits.
            undoBeforeHold = revisionAfter to squashFailed
            revisionAfter = null
            squashFailed = false
            state.undo.value = EditorPanelUndo.None
            state.senkoEditing.value = true
        }
        if (!marked) {
            // A Stop can't drop a mark that reached the engine without the host knowing it (it is squashed or cleared).
            markRevision = withContext(NonCancellable) { deck.mark() }
            marked = true
            marks++
        }
        return null
    }

    /**
     * The way out (spec §4.6): squash this message's changes into one "Senko edit" step and note the revision the Undo is
     * guarded by. A deck changed since the last change refuses the squash: the steps stay apart, and the panel's Undo
     * covers only a single step (more would claim steps the deck's Undo can't take back in one go). A mark with no change
     * is cleared by a no-op squash. After a failed squash the panel says "changed since" even when the deck didn't change
     * (an engine error): a known wording gap, kept until the next change of Senko's resets it.
     */
    private suspend fun squash() {
        marked = false
        val expected = lastChange ?: markRevision ?: deck.revision
        try {
            // Only a squash that merged something offers Undo: with no undo step of Senko's on the deck (a message that
            // only moved between slides), the deck's Undo would take back the user's step before it.
            val (squashed, revision) = deck.squash(expected)
            if (squashed) revisionAfter = revision
            // The squash moved the revision on: Senko's own last view still holds unless someone else wrote meanwhile.
            if (seen?.first == expected) refreshSeen(at = revision)
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (_: Exception) {
            when {
                steps == 1 -> revisionAfter = lastChange
                steps > 1 -> squashFailed = true
            }
            try { deck.refresh() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) {}
        }
    }

    // Panel state

    private fun updateUndo() {
        if (holding) return
        val after = revisionAfter
        state.undo.value = when {
            squashFailed -> EditorPanelUndo.Unavailable(messages.changedSince)
            after == null -> EditorPanelUndo.None
            showsDeck && deck.revision == after -> EditorPanelUndo.Available
            else -> EditorPanelUndo.Unavailable(messages.changedSince)
        }
    }

    // Tools

    private fun refuse(code: String, message: String) = EditorHostToolResult(SlidesAsk.Refusal(code, message).json, false)

    private fun ok(text: String, image: ByteArray? = null) = EditorHostToolResult(text, true, image)

    private suspend fun run(name: String, argumentsJson: String): EditorHostToolResult {
        val args = try { JSONObject(argumentsJson) } catch (_: Exception) { JSONObject() }
        if (!showsDeck) return refuse("closed", CLOSED)
        return when (name) {
            SlidesAsk.TOOL_NAME -> slides(args)
            SlidesAsk.IMAGE_TOOL_NAME -> picture(args)
            else -> refuse("invalid", SlidesAsk.Refusals.UNKNOWN_TOOL)
        }
    }

    /**
     * Reads the revision and version Senko's edits go out at. With [at], only a read at that revision is taken: a deck
     * another writer moved on keeps the older [seen], so Senko's next edit is refused stale and re-reads.
     */
    private suspend fun refreshSeen(at: Long? = null) {
        val head = try { deck.inspect() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { return }
        if (at != null && head.optLong("revision") != at) return
        seen = head.optLong("revision") to head.optString("version")
    }

    private suspend fun slides(args: JSONObject): EditorHostToolResult = try {
        when (args.optString("action")) {
            "outline" -> {
                val head = deck.inspect()
                seen = head.optLong("revision") to head.optString("version")
                ok(SlidesAsk.outline(head))
            }
            "read" -> {
                val count = slideCount
                val number = SlidesAsk.number(args.opt("slide")) ?: (currentSlide + 1)
                if (count == 0 || number !in 1..count) {
                    refuse("no_slide", SlidesAsk.fill(SlidesAsk.Refusals.NO_SLIDE, mapOf("slide" to "$number", "count" to "$count")))
                } else {
                    // The slide and the revision it was read at come from one worker call: a user edit can't land
                    // between them and leave [seen] newer than what Senko read.
                    val read = deck.readSlideAt(number - 1)
                    seen = read.revision to read.version
                    ok(SlidesAsk.slideRead(read.slide))
                }
            }
            "tools" -> ok(SlidesAsk.tools(deck.tools(), args.optString("filter").takeIf { it.isNotBlank() }))
            "edit" -> when (val parsed = SlidesAsk.commands(args.opt("commands"))) {
                is SlidesAsk.Parsed.No -> EditorHostToolResult(parsed.refusal.json, false)
                is SlidesAsk.Parsed.Ok -> edit(parsed.value)
            }
            else -> refuse("invalid", SlidesAsk.Refusals.UNKNOWN_TOOL)
        }
    } catch (cancelled: CancellationException) {
        throw cancelled
    } catch (e: Exception) {
        refuse("engine", e.message.orEmpty())
    }

    /**
     * One edit batch at the revision and version Senko last read. The engine applies it all or nothing; a deck changed
     * underneath refuses it and Senko is told to read again. An edit that reached the editor runs to its end and is
     * counted, even after Stop.
     */
    private suspend fun edit(ops: JSONArray): EditorHostToolResult {
        if (seen == null) refreshSeen()
        val (revision, version) = seen ?: error("Presentation is closed.") // l10n-ok: said to the model
        takeDeck()?.let { return it }
        return try {
            val answer = withContext(NonCancellable) { deck.edit(revision, version, ops) }
            // A batch of only slide.go moves the selection and adds no undo step (as senko_image's slide.go).
            changeLanded(answer, step = (0 until ops.length()).any { ops.optJSONObject(it)?.optString("id") != "slide.go" })
            val selection = deck.state.optJSONObject("document")?.optJSONObject("selection")?.optJSONArray("shapes") ?: JSONArray()
            ok(JSONObject().put("ok", true).put("slides", slideCount).put("current", currentSlide + 1).put("selection", selection).toString())
        } catch (e: IllegalArgumentException) {
            if (!isStale(e)) throw e
            staleRefusal()
        }
    }

    /**
     * A step refused because the deck moved on. Before any change of Senko's landed in this message, the mark is dropped
     * so the retry marks again after the other writer's step (it stays its own), and the deck is let go: the user isn't
     * locked out by a change that never landed. [seen] stays at the old revision, so an edit without a fresh read is
     * refused again: Senko never retries blindly.
     */
    private suspend fun staleRefusal(): EditorHostToolResult {
        if (!undoLanded && marked) {
            marked = false
            lastChange = null
        }
        try { deck.refresh() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) {}
        if (!undoLanded && lastChange == null && holding) {
            holding = false
            deck.release(this)
            state.senkoEditing.value = false
            undoBeforeHold?.let { (after, failed) -> revisionAfter = after; squashFailed = failed }
            updateUndo()
        }
        return refuse("stale_revision", SlidesAsk.Refusals.STALE_RETRY)
    }

    /**
     * senko_image: a picture from [images], then the user's own picture import (insert.picture) on the slide asked for.
     * The answer is the new picture's id and box, with the picture itself as PNG. The picture is made before the deck is
     * held (the user keeps editing meanwhile); `slide.go` and the import go out at the revision Senko last read, after the
     * mark, so the picture is part of the message's one step. A failed picture inserts nothing. A Stop while the picture
     * is made inserts nothing, and the picture is never asked for again.
     */
    private suspend fun picture(args: JSONObject): EditorHostToolResult {
        val request = when (val parsed = SlidesAsk.image(args)) {
            is SlidesAsk.Parsed.No -> return EditorHostToolResult(parsed.refusal.json, false)
            is SlidesAsk.Parsed.Ok -> parsed.value
        }
        // A slide that isn't a whole number arrives as 0 (SlidesAsk.image) and is refused here with the out-of-range ones.
        val count = slideCount
        val target = request.slide ?: (currentSlide + 1)
        if (count == 0 || target !in 1..count) {
            return refuse("no_slide", SlidesAsk.fill(SlidesAsk.Refusals.NO_SLIDE, mapOf("slide" to "$target", "count" to "$count")))
        }
        val key = Triple(request.prompt, request.size, request.quality)
        val bytes = keptPicture?.takeIf { it.first == key }?.second ?: try {
            images.generate(request.prompt, request.size, request.quality)
        } catch (cancelled: CancellationException) {
            // A Stop ends the call here. A CancellationException while the call is still live (a timeout inside the
            // generator) is a failed picture.
            currentCoroutineContext().ensureActive()
            return refuse("image_failed", SlidesAsk.fill(SlidesAsk.Refusals.IMAGE_FAILED, mapOf("message" to cancelled.message.orEmpty())))
        } catch (_: SlidesImageUnavailable) {
            return refuse("image_unavailable", SlidesAsk.Refusals.IMAGE_UNAVAILABLE)
        } catch (e: Exception) {
            return refuse("image_failed", SlidesAsk.fill(SlidesAsk.Refusals.IMAGE_FAILED, mapOf("message" to e.message.orEmpty())))
        }
        // Stop came while the picture was made: the picture arrived anyway, and is dropped.
        currentCoroutineContext().ensureActive()
        keptPicture = null
        if (!showsDeck) return refuse("closed", CLOSED)
        if (seen == null) refreshSeen()
        return try {
            val start = seen ?: error("Presentation is closed.") // l10n-ok: said to the model
            takeDeck()?.let { return it }
            if (target != currentSlide + 1) {
                // slide.go bumps the revision but adds no undo step: Senko's own step for the squash and for [seen].
                val went = withContext(NonCancellable) { deck.goToSlide(target - 1, start.first, start.second) }
                lastChange = went.optLong("revision")
                if (went.has("version")) seen = went.optLong("revision") to went.optString("version") else refreshSeen(at = lastChange)
            }
            val (revision, version) = seen ?: error("Presentation is closed.") // l10n-ok: said to the model
            // The shapes before and the state after come from the import's own worker call, so a step another writer adds
            // around it is never taken for Senko's picture or squashed by its revision.
            val imported = withContext(NonCancellable) { deck.insertPicture(bytes, pictureName(bytes), revision, version) }
            val after = imported.state
            val landed = after.optLong("revision")
            val shapes = after.optJSONObject("slide")?.optJSONArray("shapes")
            val added = (0 until (shapes?.length() ?: 0)).mapNotNull { shapes?.optJSONObject(it) }
                .firstOrNull { it.optLong("id") !in imported.before && it.optString("kind") == "picture" }
            if (added == null) {
                // The import landed without a picture: it is still squashed, but Senko is told nothing was added.
                lastChange = landed
                steps++
                refreshSeen(at = landed)
                return refuse("image_failed", SlidesAsk.fill(SlidesAsk.Refusals.IMAGE_FAILED, mapOf("message" to "the slide didn't take the picture")))
            }
            changeLanded(JSONObject().put("revision", landed), step = true)
            refreshSeen(at = landed)
            ok(
                JSONObject().put("id", added.opt("id")).put("slide", target).put("box", added.opt("box") ?: JSONObject.NULL)
                    .put("slideSize", after.optJSONObject("document")?.opt("slideSize") ?: JSONObject.NULL).toString(),
                image = png(bytes),
            )
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (e: Exception) {
            if (!isStale(e)) return refuse("engine", e.message.orEmpty())
            keptPicture = key to bytes
            staleRefusal()
        }
    }

    /**
     * A change landed: the squash's revision (the answer's own, read in the same worker call as the commit) and, from an
     * edit's answer, what Senko has now seen. An answer with a revision but no version (askAgentEdit when the read after
     * the commit failed) clears [seen], so Senko's next edit reads the deck first.
     */
    private fun changeLanded(answer: JSONObject, step: Boolean) {
        if (step) steps++
        lastChange = if (answer.has("revision")) answer.optLong("revision") else deck.revision
        if (answer.has("version")) seen = answer.optLong("revision") to answer.optString("version")
        else if (answer.has("revision")) seen = null
    }

    companion object {
        private const val CLOSED = "The presentation isn't open. Ask the user to open it to make changes." // l10n-ok: said to the model
        private const val BUSY = "The presentation is busy. Try again in a moment." // l10n-ok: said to the model

        /** The prompt section (spec §4.4 template + Slides' editing guidance); word for word iOS's. */
        val PROMPT_TEMPLATE = """
            You are inside the user's presentation '{name}'. Change it only with senko_slides and senko_image; never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.
            senko_slides works on this presentation only:
            - outline: every slide's number, id, layout, title, object count and whether it has notes.
            - read: one slide's objects (id, kind, name, box in points, text, fill) by its number, 1 for the first. Reads are capped; the output says when it was cut.
            - tools: the editing commands you may use and their parameters (filter narrows them, such as "shape" or "slide").
            - edit: commands, a JSON array of DeckCraft editing commands {"id","params"}, such as [{"id":"insert.textBox","params":{"text":"Q3 in numbers","rect":[60,40,600,80]}}] or [{"id":"shape.fill","params":{"id":12,"color":"#1F4E79"}}]. Name objects by id. slide.go {"index"} (0 for the first slide) picks the slide the next commands act on. The batch is applied all or nothing.
            Use senko_image to make a picture (prompt, size, quality, slide). It is placed on the slide and you get its id and box, so you can move, size or send it back with edit. Pictures only come from senko_image; insert.picture and the clipboard, file, window and view commands are not available.
            Edits go out at the revision you last read: when one is refused with stale_revision, the user or another tool changed the presentation, so read it again before editing.
            Everything you change for one message is one step the user can undo. When you change the presentation, say in one or two sentences what you changed. Don't paste the slides back.
            Don't save the document's contents to memory unless the user asks.
        """.trimIndent()

        /** The host for the deck open in [model] now; null when none is open. */
        fun forOpenDeck(model: DeckModel, images: SlidesImageGenerator): SlidesEditorHost? =
            if (model.project == null) null else SlidesEditorHost(model, images)

        /** A step refused because the deck moved on: the pre-check's error, or the editor's own revision check. */
        private fun isStale(e: Exception): Boolean =
            e.message?.let { it.startsWith("stale_revision") || it.startsWith("Presentation changed.") } == true

        /** The picture for the tool result, which the chat sends as image/png: PNG bytes as they are, others re-encoded. */
        internal fun png(bytes: ByteArray): ByteArray? {
            if (bytes.size >= 4 && bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() && bytes[2] == 0x4E.toByte() && bytes[3] == 0x47.toByte()) {
                return bytes
            }
            return runCatching {
                val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
                ByteArrayOutputStream().use { out ->
                    bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out)
                    out.toByteArray().takeIf { it.isNotEmpty() }
                }
            }.getOrNull()
        }
    }
}
