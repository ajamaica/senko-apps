package com.usesenko.app.decks.ask

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * SlidesEditorHost on a fake editor (phase 3 Task 7): the tools, prompt section and note; the lazy mark and lock; one Undo
 * step per message on every way out; the guarded panel Undo; stale edits; senko_image; parallel calls in order; the owner
 * token and the abandoned host; two decks. Scenarios ported from SlidesAskModelTest, SlidesAskOutcomeTest and
 * SlidesAskImageTest. iOS twin: SlidesEditorHostTests.swift.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SlidesEditorHostTest {
    private fun TestScope.host(deck: FakeSlidesAskHost = FakeSlidesAskHost(), images: SlidesImageGenerator = ScriptedSlidesImageGenerator()) =
        SlidesEditorHost(deck, deck.deckID.orEmpty(), images, backgroundScope)

    private suspend fun SlidesEditorHost.call(name: String, args: JSONObject): EditorHostToolResult = handle(name, args.toString())

    private fun addArgs(text: String, y: Int = 40) = JSONObject().put("action", "edit")
        .put("commands", """[{"id":"insert.textBox","params":{"text":"$text","rect":[40,$y,300,50]}}]""")

    /** An edit batch adding a text box holding [text]. */
    private suspend fun SlidesEditorHost.add(text: String, y: Int = 40) = call(SlidesAsk.TOOL_NAME, addArgs(text, y))

    private suspend fun SlidesEditorHost.outline() = call(SlidesAsk.TOOL_NAME, JSONObject().put("action", "outline"))

    private suspend fun SlidesEditorHost.end(outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        endMessage(outcome)
        settled()
    }

    /** The user's own command, as DeckModel.task runs it: nothing while a task (or Ask's hold) has the deck. */
    private fun FakeSlidesAskHost.userEdit(text: String) { if (!busy) outside(text) }

    private fun FakeSlidesAskHost.picturesOn(slide: Int) = slides[slide].filter { it.optString("kind") == "picture" }

    // Surface

    @Test fun toolsAreTheSlidesAskTools() = runTest {
        val host = host()
        assertEquals(listOf(SlidesAsk.TOOL, SlidesAsk.IMAGE_TOOL), host.tools)
        assertSame("the schemas are the shared ones (SlidesAskTest checks them against agent-prompts.json)", SlidesAsk.TOOL, host.tools[0])
        assertSame(SlidesAsk.IMAGE_TOOL, host.tools[1])
    }

    @Test fun documentRefAndPromptSection() = runTest {
        val deck = FakeSlidesAskHost("6F9619FF-8B86-D011-B42D-00C04FC964FF")
        val host = host(deck)
        assertEquals("slides", host.documentRef.kind)
        assertEquals("6F9619FF-8B86-D011-B42D-00C04FC964FF", host.documentRef.id)
        assertEquals("Budget", host.documentRef.name)
        val prompt = host.promptSection
        assertTrue(prompt, prompt.startsWith("You are inside the user's presentation 'Budget'. Change it only with senko_slides and senko_image; " +
            "never recreate it as a file or describe edits instead of making them, unless the user asks for a file. Read before you edit.\n"))
        assertTrue(prompt, prompt.contains("- outline: ") && prompt.contains("- edit: ") && prompt.contains("senko_image"))
        assertTrue(prompt, prompt.contains("stale_revision") && prompt.contains("read it again"))
        assertTrue(prompt, prompt.contains("Don't save the document's contents to memory unless the user asks."))
        assertFalse("the chat keeps the conversation now", prompt.contains("Each request stands alone"))
        assertFalse(prompt.contains("{name}"))
        deck.deckName = "Q3"
        host.deckChanged()
        assertEquals("the name follows a rename", "Q3", host.documentRef.name)
        assertTrue(host.promptSection.startsWith("You are inside the user's presentation 'Q3'."))
    }

    @Test fun contextNoteHasTheSlideAndTheChip() = runTest {
        val deck = FakeSlidesAskHost().apply { box("Text") }
        deck.selected = listOf(deck.slides[0][0].getLong("id"))
        val host = host(deck)
        var note = host.contextNote()
        assertTrue(note, note.contains("Presentation: Budget"))
        assertTrue(note, note.contains("Slide 1 of 1"))
        assertFalse(note, note.contains("Selected"))
        assertEquals("Slide 1 of 1", host.state.contextLine.value)
        host.setChip(withSelection = true)
        val chip = host.state.chip.value!!
        assertEquals("Text Box 1 · Slide 1", chip.label)
        note = host.contextNote()
        assertTrue(note, note.contains("Selected: ${chip.label}") && note.contains(", id ") && note.contains(": \"Text\""))
        host.state.onRemoveChip()
        assertNull(host.state.chip.value)
        note = host.contextNote()
        assertFalse("removing the chip drops it: $note", note.contains("Selected"))
        host.setChip(withSelection = true)
        host.setChip(withSelection = false)
        assertNull("the top bar and the ribbon open with no chip", host.state.chip.value)
        deck.slides += mutableListOf<JSONObject>()
        deck.current = 1
        host.deckChanged()
        assertEquals("Slide 2 of 2", host.state.contextLine.value)
        assertTrue(host.contextNote().contains("Slide 2 of 2"))
    }

    // Mark, lock and one Undo step

    @Test fun anEditTakesTheMarkAndTheLockOnceAndTwoEditsAreOneStep() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        val read = host.outline()
        assertTrue(read.text, read.success)
        assertEquals("reads never mark", 0, host.marks)
        assertEquals("reads never lock", 0, host.holds)
        assertFalse(deck.busy)
        assertFalse(host.state.senkoEditing.value)
        val one = host.add("One")
        assertTrue(one.text, one.success)
        assertEquals(1, host.marks)
        assertEquals(1, host.holds)
        assertTrue(deck.holding)
        assertSame("the host owns the hold", host, deck.holder)
        assertTrue(host.state.senkoEditing.value)
        val two = host.add("Two", y = 120)
        assertTrue(two.text, two.success)
        assertEquals("the mark is taken once per message", 1, host.marks)
        assertEquals("the lock is taken once per message", 1, host.holds)
        host.end()
        assertFalse(deck.holding)
        assertFalse(deck.busy)
        assertFalse(host.state.senkoEditing.value)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertEquals(listOf("Senko edit"), deck.undoLabels)
        host.undo()
        assertTrue("one Undo takes both back", deck.texts().isEmpty())
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    @Test fun theNextMessageEditsWithoutAReadAndIsItsOwnStep() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("One")
        host.end()
        host.beginMessage()
        val two = host.add("Two", y = 120)
        assertTrue("the squash didn't make Senko's own view stale: ${two.text}", two.success)
        host.end()
        assertEquals(2, host.marks)
        assertEquals(listOf("Senko edit", "Senko edit"), deck.undoLabels)
        host.undo()
        assertEquals("each message is its own step", listOf("One"), deck.texts())
    }

    @Test fun thePanelsUndoTakesTheMessageBack() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("One")
        host.add("Two", y = 120)
        host.end(EditorMessageOutcome.FAILED)
        assertEquals("an error still squashes", EditorPanelUndo.Available, host.state.undo.value)
        host.state.onUndo()
        host.settled()
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertTrue(deck.texts().isEmpty())
    }

    @Test fun undoAfterAUserChangeIsUnavailable() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("Senko")
        host.end()
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        deck.userEdit("Mine")
        host.deckChanged()
        assertEquals(EditorPanelUndo.Unavailable("The deck changed since, so Undo is off."), host.state.undo.value)
        assertFalse(host.canUndo)
        host.state.onUndo()
        host.settled()
        assertEquals("Undo did nothing", listOf("Senko", "Mine"), deck.texts())
    }

    /** Review Focus 1: before Senko's first change the user edits freely; from it until the message ends, user edits wait. */
    @Test fun aUserEditWhileLockedIsRefused() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.outline()
        deck.userEdit("Before")
        assertTrue("reading doesn't lock", "Before" in deck.texts())
        host.outline()
        val senko = host.add("Senko")
        assertTrue(senko.text, senko.success)
        deck.userEdit("Mine")
        assertFalse("a user command doesn't start while Senko edits", "Mine" in deck.texts())
        host.end(EditorMessageOutcome.STOPPED)
        deck.userEdit("After")
        assertTrue("After" in deck.texts())
        assertEquals("the user's steps are their own", listOf("Text Box", "Senko edit", "Text Box"), deck.undoLabels)
        deck.undo(deck.revision)
        deck.undo(deck.revision)
        assertEquals("Undo never removes the user's edit before Senko's", listOf("Before"), deck.texts())
    }

    /** Review Focus 2: the editor closes mid-message; the message still squashes into one step and lets the deck go. */
    @Test fun stoppedWithTheDeckClosingStillSquashesAndReleases() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("One")
        host.add("Two", y = 120)
        deck.closing = true
        host.end(EditorMessageOutcome.STOPPED)
        assertFalse(deck.busy)
        assertFalse(deck.holding)
        assertFalse(host.state.senkoEditing.value)
        assertEquals("squashed before the deck closed", listOf("Senko edit"), deck.undoLabels)
        deck.closing = false
        host.deckChanged()
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertTrue(deck.texts().isEmpty())
    }

    @Test fun everyOutcomeSquashes() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        EditorMessageOutcome.entries.forEachIndexed { index, outcome ->
            host.beginMessage()
            host.add("A$index", y = 40 + index * 60)
            host.add("B$index", y = 70 + index * 60)
            host.end(outcome)
            assertFalse("$outcome", deck.busy)
            assertEquals("$outcome", List(index + 1) { "Senko edit" }, deck.undoLabels)
        }
        host.undo()
        assertFalse("A3" in deck.texts() || "B3" in deck.texts())
        assertTrue("B2" in deck.texts())
    }

    /**
     * Ruling R4: the chat runs a turn's tool calls in parallel (up to 10). Calls started together run one after the other
     * in the host, in the order they came, never interleaved: one mark, one lock, no false stale refusal, and the message's
     * end, queued while they still run, squashes after the last of them.
     */
    @Test fun parallelCallsRunInOrderWithoutInterleaving() = runTest {
        val deck = FakeSlidesAskHost().apply { editDelayMs = 100 }
        val host = host(deck)
        host.beginMessage()
        host.outline()
        val texts = (1..5).map { "Box$it" }
        val calls = texts.mapIndexed { i, text -> async { host.add(text, y = 40 + i * 60) } }
        runCurrent()
        host.endMessage(EditorMessageOutcome.COMPLETED)
        val results = calls.awaitAll()
        host.settled()
        assertTrue(results.joinToString("\n") { it.text }, results.all { it.success })
        assertEquals("each edit ends before the next starts, in call order", texts.flatMap { listOf("edit>$it", "edit<$it") }, deck.editLog)
        assertEquals(texts, deck.texts())
        assertEquals(1, host.marks)
        assertEquals(1, host.holds)
        assertEquals("the end squashed after the last call", listOf("Senko edit"), deck.undoLabels)
        assertFalse(deck.holding)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertTrue("one Undo takes them all back", deck.texts().isEmpty())
    }

    /** The next message starts before the last one's squash ran; that squash still takes its own step. */
    @Test fun theNextMessageStartingEarlyDoesntLoseTheSquash() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("One")
        host.add("Two", y = 120)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.beginMessage()
        host.settled()
        assertFalse(deck.busy)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        assertEquals(listOf("Senko edit"), deck.undoLabels)
    }

    /** The host's editor now shows another deck: the host's edits are refused, and nothing is held. */
    @Test fun aHostWhoseEditorShowsAnotherDeckRefusesEdits() = runTest {
        val deck = FakeSlidesAskHost("deck-a")
        val host = host(deck)
        deck.deckID = "deck-b"
        host.beginMessage()
        val result = host.add("Senko")
        assertFalse(result.success)
        assertTrue(result.text, result.text.contains("\"closed\"") && result.text.contains("isn't open"))
        assertEquals(0, host.holds)
        assertTrue(host.contextNote().contains("The presentation isn't open."))
        host.end()
        assertTrue(deck.texts().isEmpty())
        assertFalse(deck.busy)
    }

    // Stale revisions

    /** A stale edit with nothing of Senko's landed lets the deck go again; the user isn't locked out. */
    @Test fun aStaleFirstEditLetsTheDeckGo() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.outline()
        deck.outside("Chat")
        val stale = host.add("Senko")
        assertTrue(stale.text, stale.text.contains("stale_revision"))
        assertFalse(deck.holding)
        assertFalse(deck.busy)
        assertFalse(host.state.senkoEditing.value)
        deck.userEdit("Mine")
        assertTrue("the user edits again", "Mine" in deck.texts())
        host.end()
    }

    /**
     * Review Focus 5: a change between Senko's read and edit is refused stale with re-read guidance; a blind retry is
     * refused again; after a read the edit lands, and the other writer's step stays its own.
     */
    @Test fun aStaleEditIsRefusedWithReReadGuidance() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.outline()
        deck.outside("Chat")
        val stale = host.add("Senko")
        assertFalse(stale.success)
        assertTrue(stale.text, stale.text.contains("stale_revision") && stale.text.contains("Read it again"))
        val blind = host.add("Senko")
        assertFalse("never retried blindly", blind.success)
        assertTrue(blind.text, blind.text.contains("stale_revision"))
        host.outline()
        val retry = host.add("Senko")
        assertTrue(retry.text, retry.success)
        host.end()
        assertEquals(listOf("Chat", "Senko"), deck.texts())
        assertEquals(listOf("Text Box", "Senko edit"), deck.undoLabels)
        host.undo()
        assertEquals("the other writer's step was never merged", listOf("Chat"), deck.texts())
    }

    /** The lazy mark: another writer's step before Senko's first change is never merged into "Senko edit". */
    @Test fun theMarkWaitsForTheFirstChange() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        deck.outside("Chat")
        host.outline()
        host.add("Senko")
        host.end()
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertEquals("the earlier step stays its own", listOf("Chat"), deck.texts())
    }

    /** Another writer after Senko's last change, before the squash: nothing merged, and the panel's Undo is off. */
    @Test fun anOutsideEditBeforeTheSquashKeepsStepsApart() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("Senko")
        deck.outsideBeforeSquash = "Chat"
        host.end()
        assertNotEquals("the squash was refused", "Senko edit", deck.undoLabels.last())
        assertEquals(EditorPanelUndo.Unavailable("The deck changed since, so Undo is off."), host.state.undo.value)
        assertFalse(host.canUndo)
    }

    /** A failed squash never leaves Undo claiming more than the deck's Undo takes back: one step offers it, more don't. */
    @Test fun aFailedSquashNeverClaimsMoreThanUndoTakesBack() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("One")
        host.add("Two", y = 120)
        deck.failSquash = true
        host.end()
        assertFalse(deck.holding)
        assertEquals(listOf("Edit presentation", "Edit presentation"), deck.undoLabels)
        assertTrue(host.state.undo.value is EditorPanelUndo.Unavailable)
        assertFalse("the deck's Undo would take back only Two", host.canUndo)
        host.state.onUndo()
        host.settled()
        assertEquals(listOf("One", "Two"), deck.texts())

        host.beginMessage()
        host.add("Three", y = 200)
        deck.failSquash = true
        host.end()
        assertEquals("one step: the deck's Undo is exactly the message", EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertEquals(listOf("One", "Two"), deck.texts())
    }

    // Owner token and abandon

    /**
     * One host's view of the shared editor, as ModelSlidesAskHost over DeckModel: it remembers the owner of its latest
     * hold, and every mutating step goes out as that owner through DeckModel's own [AskHold] check (DeckModel.askStep).
     */
    private class OwnedDeck(val deck: FakeSlidesAskHost) : SlidesAskHost by deck {
        private var owner: Any = this
        override fun hold(owner: Any) = deck.hold(owner).also { if (it) this.owner = owner }
        override fun release(owner: Any) = deck.release(owner)
        override suspend fun edit(revision: Long, version: String, ops: JSONArray): JSONObject { deck.lock.checkStep(owner); return deck.edit(revision, version, ops) }
        override suspend fun goToSlide(index: Int, revision: Long, version: String): JSONObject { deck.lock.checkStep(owner); return deck.goToSlide(index, revision, version) }
        override suspend fun insertPicture(bytes: ByteArray, name: String, revision: Long, version: String): SlidesAskHost.PictureImport {
            deck.lock.checkStep(owner); return deck.insertPicture(bytes, name, revision, version)
        }
        override suspend fun mark(): Long { deck.lock.checkStep(owner); return deck.mark() }
        override suspend fun squash(revision: Long): Pair<Boolean, Long> { deck.lock.checkStep(owner); return deck.squash(revision) }
        override suspend fun refresh() { deck.lock.checkStep(owner); deck.refresh() }
    }

    /**
     * The owner token (DeckModel.askHold/askRelease/askStep through [AskHold]): an old host abandoned mid-message can't
     * step under, squash under or release a newer host's hold, and its late end changes nothing.
     */
    @Test fun anOldHostsLateStepsAndEndCantActUnderANewerHold() = runTest {
        val deck = FakeSlidesAskHost()
        val oldDeck = OwnedDeck(deck)
        val newerDeck = OwnedDeck(deck)
        val old = SlidesEditorHost(oldDeck, "", ScriptedSlidesImageGenerator(), backgroundScope)
        val newer = SlidesEditorHost(newerDeck, "", ScriptedSlidesImageGenerator(), backgroundScope)
        old.beginMessage()
        old.add("Old")
        old.abandon()
        assertFalse(deck.holding)
        newer.beginMessage()
        newer.outline()
        newer.add("New", y = 120)
        assertSame(newer, deck.holder)
        // The old host's adapter, still carrying its old owner: every step it sends is refused, changing nothing.
        val ops = JSONArray().put(JSONObject().put("id", "insert.textBox").put("params", JSONObject().put("text", "Late")))
        val late = runCatching { oldDeck.edit(deck.revision, deck.version, ops) }
        assertTrue("a late step is refused: $late", late.exceptionOrNull()?.message?.contains("isn't holding") == true)
        assertTrue(runCatching { oldDeck.squash(deck.revision) }.isFailure)
        assertTrue(runCatching { oldDeck.mark() }.isFailure)
        oldDeck.release(old)
        assertSame("a release by a non-owner does nothing", newer, deck.holder)
        old.end(EditorMessageOutcome.STOPPED)
        assertSame("the newer hold survives the old host's end", newer, deck.holder)
        assertEquals(listOf("Old", "New"), deck.texts())
        newer.end()
        assertFalse(deck.holding)
        assertEquals(listOf("Senko edit", "Senko edit"), deck.undoLabels)
    }

    /** The deck closed mid-message: abandon squashes, then lets go; the host never takes a fresh hold afterwards. */
    @Test fun anAbandonedHostSquashesReleasesAndNeverHoldsAgain() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.add("One")
        host.add("Two", y = 120)
        host.abandon()
        assertTrue(host.detached)
        assertEquals("squashed before the release", listOf("Senko edit"), deck.undoLabels)
        assertFalse(deck.holding)
        assertFalse(host.state.senkoEditing.value)
        val late = host.add("Late", y = 200)
        assertFalse(late.success)
        assertTrue(late.text, late.text.contains("\"closed\""))
        assertFalse("no fresh hold", deck.holding)
        assertEquals(1, host.holds)
        host.end(EditorMessageOutcome.STOPPED)
        assertEquals(listOf("One", "Two"), deck.texts())
        assertEquals(listOf("Senko edit"), deck.undoLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    /** A host abandoned before its first change is detached too: a later edit never takes the deck. */
    @Test fun aHostAbandonedBeforeItsFirstChangeNeverHolds() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck)
        host.beginMessage()
        host.outline()
        host.abandon()
        assertTrue(host.detached)
        val late = host.add("Late")
        assertFalse(late.success)
        assertEquals(0, host.holds)
        assertFalse(deck.holding)
        host.end()
    }

    // senko_image

    @Test fun senkoImageLandsOnTheSlideAndReturnsThePicture() = runTest {
        val deck = FakeSlidesAskHost().apply { slides += mutableListOf<JSONObject>(); current = 1 }
        val images = ScriptedSlidesImageGenerator()
        val host = host(deck, images)
        host.beginMessage()
        val result = host.call(SlidesAsk.IMAGE_TOOL_NAME, JSONObject().put("prompt", "A mountain").put("slide", 1))
        assertTrue(result.text, result.success)
        assertArrayEquals("the picture goes back as PNG", ScriptedSlidesImageGenerator.PNG, result.imagePng)
        assertEquals(listOf(Triple("A mountain", "1536x1024", "auto")), images.requests)
        val answer = JSONObject(result.text)
        assertEquals(1, answer.getInt("slide"))
        assertEquals(4, answer.getJSONArray("box").length())
        assertEquals(2, answer.getJSONArray("slideSize").length())
        assertEquals(answer.getLong("id"), deck.picturesOn(0).single().getLong("id"))
        assertEquals(1, host.holds)
        host.add("Caption")
        host.end()
        assertEquals("the picture and the caption are one step", listOf("Senko edit"), deck.undoLabels)
        host.undo()
        assertTrue("the picture goes with one Undo", deck.picturesOn(0).isEmpty())
        assertFalse(deck.slides[0].any { it.optString("text") == "Caption" })
    }

    @Test fun aFailedPictureInsertsNothingAndDoesntLock() = runTest {
        val deck = FakeSlidesAskHost()
        val host = host(deck, ScriptedSlidesImageGenerator(failure = "[credits_exhausted] No picture credits left."))
        host.beginMessage()
        val result = host.call(SlidesAsk.IMAGE_TOOL_NAME, JSONObject().put("prompt", "A mountain"))
        assertFalse(result.success)
        assertNull(result.imagePng)
        assertTrue(result.text, result.text.contains("image_failed") && result.text.contains("Nothing was added"))
        assertEquals(0, host.holds)
        assertEquals(0, host.marks)
        val unavailable = host(deck, ManagedSlidesImageGenerator(entry = { null }, request = { _, _, _, _, _ -> error("never") }))
            .call(SlidesAsk.IMAGE_TOOL_NAME, JSONObject().put("prompt", "x"))
        assertTrue(unavailable.text, unavailable.text.contains("image_unavailable"))
        host.end()
        assertTrue(deck.pictures.isEmpty())
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
    }

    /** A Stop while the picture is made: the picture that arrives anyway is never inserted, and was asked for once. */
    @Test fun stopWhileAPictureIsGeneratingInsertsNothing() = runTest {
        val deck = FakeSlidesAskHost()
        val gate = CompletableDeferred<Unit>()
        val images = ScriptedSlidesImageGenerator(gate = gate)
        val host = host(deck, images)
        host.beginMessage()
        host.add("Before")
        val running = async { runCatching { host.call(SlidesAsk.IMAGE_TOOL_NAME, JSONObject().put("prompt", "A mountain")) } }
        runCurrent()
        assertEquals(1, images.requests.size)
        running.cancel()
        host.endMessage(EditorMessageOutcome.STOPPED)
        gate.complete(Unit)
        host.settled()
        assertTrue("the late picture was not inserted", deck.pictures.isEmpty())
        assertEquals("one picture request, never repeated", listOf("A mountain"), images.requests.map { it.first })
        assertFalse(deck.busy)
        assertEquals(listOf("Senko edit"), deck.undoLabels)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    /** A picture import refused stale keeps the picture: the retry after a read imports it without making it again. */
    @Test fun aStalePictureIsKeptForTheRetry() = runTest {
        val deck = FakeSlidesAskHost().apply { staleInserts = 1 }
        val images = ScriptedSlidesImageGenerator()
        val host = host(deck, images)
        host.beginMessage()
        host.outline()
        val stale = host.call(SlidesAsk.IMAGE_TOOL_NAME, JSONObject().put("prompt", "A mountain"))
        assertTrue(stale.text, stale.text.contains("stale_revision"))
        assertFalse("nothing of Senko's landed: the deck is free", deck.holding)
        host.outline()
        val retry = host.call(SlidesAsk.IMAGE_TOOL_NAME, JSONObject().put("prompt", "A mountain"))
        assertTrue(retry.text, retry.success)
        assertEquals("made once", 1, images.requests.size)
        assertEquals(1, deck.pictures.size)
        host.end()
        assertEquals(listOf("Text Box", "Senko edit"), deck.undoLabels)
    }

    // slide.go and reads

    /** An edit batch of only slide.go adds no undo step: no Undo is offered, and the user's earlier step stays. */
    @Test fun aSlideGoOnlyMessageOffersNoUndo() = runTest {
        val deck = FakeSlidesAskHost().apply { slides += mutableListOf<JSONObject>() }
        val host = host(deck)
        deck.userEdit("Mine")
        host.beginMessage()
        val go = host.call(SlidesAsk.TOOL_NAME, JSONObject().put("action", "edit").put("commands", """[{"id":"slide.go","params":{"index":1}}]"""))
        assertTrue(go.text, go.success)
        assertEquals(1, deck.current)
        host.end()
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertFalse(host.canUndo)
        host.state.onUndo()
        host.settled()
        assertEquals("the user's step is intact", listOf("Mine"), deck.texts())
        assertEquals(listOf("Text Box"), deck.undoLabels)

        // The same with the squash failing: still no Undo.
        host.beginMessage()
        host.call(SlidesAsk.TOOL_NAME, JSONObject().put("action", "edit").put("commands", """[{"id":"slide.go","params":{"index":0}}]"""))
        deck.failSquash = true
        host.end()
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertFalse(host.canUndo)
    }

    /** A picture whose import fails after senko_image's slide.go: nothing of Senko's to undo, so no Undo. */
    @Test fun aPictureFailingAfterSlideGoOffersNoUndo() = runTest {
        val deck = FakeSlidesAskHost().apply { slides += mutableListOf<JSONObject>(); current = 1 }
        val host = host(deck)
        deck.userEdit("Mine")
        deck.failInsert = true
        host.beginMessage()
        val result = host.call(SlidesAsk.IMAGE_TOOL_NAME, JSONObject().put("prompt", "A mountain").put("slide", 1))
        assertFalse(result.success)
        assertEquals("slide.go ran", 0, deck.current)
        host.end()
        assertEquals(EditorPanelUndo.None, host.state.undo.value)
        assertFalse(host.canUndo)
        assertEquals(listOf("Text Box"), deck.undoLabels)
    }

    /**
     * A read takes the slide and its revision in one call: a user edit right after the read leaves [seen] at the read's
     * revision, so the next edit is refused stale instead of going out over a slide Senko never saw.
     */
    @Test fun aReadTakesTheSlideAndItsRevisionTogether() = runTest {
        val deck = FakeSlidesAskHost().apply { box("Title") }
        val host = host(deck)
        host.beginMessage()
        deck.outsideAfterRead = "Mine"
        val read = host.call(SlidesAsk.TOOL_NAME, JSONObject().put("action", "read").put("slide", 1))
        assertTrue(read.text, read.success)
        assertFalse("the read came before the user's edit", read.text.contains("Mine"))
        val edit = host.add("Senko", y = 200)
        assertFalse("the edit went out at the read's revision: ${edit.text}", edit.success)
        assertTrue(edit.text, edit.text.contains("stale_revision"))
        host.end()
        assertEquals(listOf("Title", "Mine"), deck.texts())
    }

    // Two decks

    /** Review Focus 4: two open decks, two hosts; each edits only its own deck. */
    @Test fun twoHostsEditOnlyTheirOwnDecks() = runTest {
        val first = FakeSlidesAskHost("deck-a")
        val second = FakeSlidesAskHost("deck-b")
        val a = host(first)
        val b = host(second)
        assertNotEquals(a.documentRef, b.documentRef)
        a.beginMessage(); b.beginMessage()
        a.add("Alpha")
        b.add("Beta")
        a.end(); b.end()
        assertEquals(listOf("Alpha"), first.texts())
        assertEquals(listOf("Beta"), second.texts())
        assertEquals(EditorPanelUndo.Available, a.state.undo.value)
        assertEquals(EditorPanelUndo.Available, b.state.undo.value)
    }
}
