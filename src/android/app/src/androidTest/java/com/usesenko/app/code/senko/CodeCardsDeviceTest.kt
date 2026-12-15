package com.usesenko.app.code.senko

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeCommandRequest
import com.usesenko.app.code.core.CodeCommandResult
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeRecent
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.senko.cards.CodeApprovalCard
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.ui.CodeWorkspaceModel
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import com.usesenko.app.ui.chat.detach
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.host.EditorToolCards
import com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider
import com.usesenko.app.ui.editor.host.ScriptedEditorTurns
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Code's cards and Undo (Phase 3 Task 8) on the device's real engine: a diff card's Undo (the engine's own at Senko's
 * revision, otherwise by its hunks, keeping the person's typing elsewhere and refusing where they typed into Senko's
 * change), the panel's one Undo per message (all files or none, only the latest message), the cards kept per project and
 * drawn per call only while the project's host is attached, approvals bound to their request, Accept and Undo
 * single-shot, and repeated provider ids. iOS twins: CodeCardsTests and CodeCardsFixTests.
 */
@RunWith(AndroidJUnit4::class)
class CodeCardsDeviceTest {
    private val fx = CodeSenkoFixture("CodeCards")
    private val fifty = (1..50).joinToString("\n") { "line$it" } + "\n"

    @After fun tearDown() {
        fx.tearDown()
    }

    private fun workspace(files: Map<String, String>, vararg tabs: String, attach: Boolean = false): Triple<CodeWorkspaceModel, CodeEditorHost, CodeRecent> {
        val recent = fx.project(files)
        val (model, host) = fx.workspace(recent, open = tabs.toList(), attach = attach)
        return Triple(model, host, recent)
    }

    private fun buffer(model: CodeWorkspaceModel, path: String) = onMain { model.tabs.first { it.path == path }.buffer }

    private fun type(host: CodeEditorHost, buffer: Long, text: String, line: Int, col: Int = 0): CodeCommandResult = onMain {
        val session = host.session!!
        session.command(CodeCommandRequest(buffer, session.info(buffer).revision, listOf(CodeSel.caret(CodePos(line, col))), CodeCommand.Insert(text)))
    }

    private fun text(host: CodeEditorHost, buffer: Long) = onMain { host.session!!.wholeText(buffer) }
    private fun revision(host: CodeEditorHost, buffer: Long) = onMain { host.session!!.info(buffer).revision }
    private fun key(host: CodeEditorHost, provider: String) = onMain { host.cards.keys(provider).last() }
    private fun diff(host: CodeEditorHost, provider: String) = onMain { host.cards.latest(provider)?.diff }

    private fun main(block: suspend () -> Unit) = runBlocking(Dispatchers.Main) { withTimeout(60_000) { block() } }

    private fun undoCard(host: CodeEditorHost, key: String) = main { host.undoCard(key) }

    /** One message's edits, through the host as the chat drives it (begin, the calls, end), and the panel's Undo worked out. */
    private fun message(host: CodeEditorHost, vararg calls: Triple<String, org.json.JSONObject, String>, outcome: EditorMessageOutcome = EditorMessageOutcome.COMPLETED) {
        onMain { host.beginMessage() }
        for ((name, a, id) in calls) {
            val result = fx.call(host, name, a, id)
            assertTrue(result.text, result.success)
        }
        onMain { host.endMessage(outcome) }
        main { host.messageUndoCheck?.join() }
    }

    // A card's Undo

    @Test fun undoAtSameRevisionUsesEngineUndo() {
        val (model, host, recent) = workspace(mapOf("a.txt" to fifty), "a.txt")
        val b = buffer(model, "a.txt")
        val edit = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "line10\n", "new_string" to "TEN\n"), "e1")
        assertTrue(edit.text, edit.success)
        val card = diff(host, "e1")!!
        assertEquals(CodeDiffCard.State.APPLIED, card.state)
        assertEquals(revision(host, b), card.revisionAfter)
        assertEquals(1, card.added)
        assertEquals(1, card.removed)
        undoCard(host, key(host, "e1"))
        assertEquals("the engine's own undo", 1, onMain { host.engineUndosForTests })
        assertEquals(fifty, text(host, b))
        assertEquals("saved", fifty, fx.text(recent, "a.txt"))
        assertEquals(CodeDiffCard.State.UNDONE, diff(host, "e1")?.state)
    }

    /** Senko changes line 10, the person then types on line 40; Undo takes back line 10 only, the typing stays, in one new revision. */
    @Test fun undoAfterUserTypingRevertsOnlySenko() {
        val (model, host) = workspace(mapOf("a.txt" to fifty), "a.txt")
        val b = buffer(model, "a.txt")
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "line10\n", "new_string" to "TEN\n"), "e1")
        type(host, b, "typed ", line = 39)
        val before = revision(host, b)
        undoCard(host, key(host, "e1"))
        val now = text(host, b).split("\n")
        assertEquals("Senko's change is back", "line10", now[9])
        assertEquals("the typing stays", "typed line40", now[39])
        assertEquals("one new revision", before + 1, revision(host, b))
        assertEquals(0, onMain { host.engineUndosForTests })
        assertEquals(CodeDiffCard.State.UNDONE, diff(host, "e1")?.state)
    }

    /** The person typed inside Senko's change: Undo is refused and nothing changes. */
    @Test fun undoInsideTypedHunkIsRefused() {
        val (model, host) = workspace(mapOf("a.txt" to fifty), "a.txt")
        val b = buffer(model, "a.txt")
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "line10\n", "new_string" to "TEN\n"), "e1")
        type(host, b, "X", line = 9, col = 1) // "TXEN"
        val before = text(host, b)
        val r = revision(host, b)
        undoCard(host, key(host, "e1"))
        assertEquals(CodeDiffCard.State.UNDO_REFUSED, diff(host, "e1")?.state)
        assertEquals("nothing written", before, text(host, b))
        assertEquals(r, revision(host, b))
    }

    /** A deleted line has no new lines to find: its context finds it, and the line comes back. */
    @Test fun undoOfDeletionHunkUsesContext() {
        val (model, host) = workspace(mapOf("a.txt" to fifty), "a.txt")
        val b = buffer(model, "a.txt")
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "line10\n", "new_string" to ""), "e1")
        val card = diff(host, "e1")!!
        assertEquals(emptyList<String>(), card.hunks.first().new)
        assertEquals(listOf("line10"), card.hunks.first().old)
        type(host, b, "typed ", line = 38)
        undoCard(host, key(host, "e1"))
        val now = text(host, b).split("\n")
        assertEquals("line10", now[9])
        assertEquals("typed line40", now[39])
        assertEquals(51, now.size)
    }

    // The panel's Undo

    @Test fun messageUndoRevertsEveryFile() {
        val (model, host) = workspace(mapOf("a.txt" to fifty, "b.txt" to "b1\nb2\n"), "a.txt", "b.txt")
        val a = buffer(model, "a.txt")
        val b = buffer(model, "b.txt")
        message(host, Triple("file_edit", args("path" to "a.txt", "old_string" to "line10", "new_string" to "TEN"), "e1"),
            Triple("file_edit", args("path" to "b.txt", "old_string" to "b2", "new_string" to "B2"), "e2"))
        assertEquals(EditorPanelUndo.Available, onMain { host.state.undo.value })
        val ra = revision(host, a)
        val rb = revision(host, b)
        onMain { host.state.onUndo() }
        assertNotNull(waitFor(20_000) { diff(host, "e2")?.state?.takeIf { it == CodeDiffCard.State.UNDONE } })
        assertEquals(fifty, text(host, a))
        assertEquals("b1\nb2\n", text(host, b))
        assertEquals("one revision each", ra + 1, revision(host, a))
        assertEquals(rb + 1, revision(host, b))
        assertEquals(EditorPanelUndo.None, waitFor { onMain { host.state.undo.value }.takeIf { it == EditorPanelUndo.None } })
    }

    /** The person typed inside one file's change: the panel's Undo is off and writes nothing; the other file's card Undo still works. */
    @Test fun messageUndoOffWhenOneFileCantUndo() {
        val (model, host) = workspace(mapOf("a.txt" to fifty, "b.txt" to "b1\nb2\n"), "a.txt", "b.txt")
        val a = buffer(model, "a.txt")
        val b = buffer(model, "b.txt")
        onMain { host.beginMessage() }
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "line10", "new_string" to "TEN"), "e1")
        fx.call(host, "file_edit", args("path" to "b.txt", "old_string" to "b2", "new_string" to "B2"), "e2")
        type(host, a, "X", line = 9, col = 1)
        onMain { host.endMessage(EditorMessageOutcome.COMPLETED) }
        main { host.messageUndoCheck?.join() }
        assertEquals(EditorPanelUndo.Unavailable("You changed a file Senko edited. Undo it file by file."), onMain { host.state.undo.value })
        val textA = text(host, a)
        val textB = text(host, b)
        main { host.undoMessage() }
        assertEquals("nothing written", textA, text(host, a))
        assertEquals("nothing written, also in the file that could", textB, text(host, b))
        undoCard(host, key(host, "e2"))
        assertEquals("the other card's Undo works", "b1\nb2\n", text(host, b))
    }

    @Test fun onlyLatestMessageOffersUndo() {
        val (model, host) = workspace(mapOf("a.txt" to "a1\n", "b.txt" to "b1\n"), "a.txt", "b.txt")
        val a = buffer(model, "a.txt")
        val b = buffer(model, "b.txt")
        message(host, Triple("file_edit", args("path" to "a.txt", "old_string" to "a1", "new_string" to "A1"), "e1"))
        assertEquals(EditorPanelUndo.Available, onMain { host.state.undo.value })
        message(host, Triple("file_edit", args("path" to "b.txt", "old_string" to "b1", "new_string" to "B1"), "e2"))
        main { host.undoMessage() }
        assertEquals("the latest message is taken back", "b1\n", text(host, b))
        assertEquals("the earlier one isn't", "A1\n", text(host, a))
        assertEquals("its card still offers its own Undo", CodeDiffCard.State.APPLIED, diff(host, "e1")?.state)
        // A message that changed nothing offers none.
        message(host, Triple("file_read", args("path" to "a.txt"), "r1"))
        assertEquals(EditorPanelUndo.None, onMain { host.state.undo.value })
    }

    /** Done, Stop, an error, a limit, and the chat letting go mid-run: Senko is no longer editing and Undo is worked out. */
    @Test fun endMessageOnEveryOutcome() {
        val (_, host) = workspace(mapOf("a.txt" to "a1\n"), "a.txt")
        EditorMessageOutcome.values().forEachIndexed { index, outcome ->
            onMain { host.beginMessage() }
            val (from, to) = if (index % 2 == 0) "a1" to "A1" else "A1" to "a1"
            fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to from, "new_string" to to), "e$index")
            assertTrue("$outcome: editing after the first change", onMain { host.state.senkoEditing.value })
            onMain { host.endMessage(outcome) }
            assertFalse("$outcome", onMain { host.state.senkoEditing.value })
            main { host.messageUndoCheck?.join() }
            assertEquals("$outcome", EditorPanelUndo.Available, onMain { host.state.undo.value })
        }

        // The chat lets go mid-run (the panel closing, the app going to the background).
        val (_, detaching) = workspace(mapOf("b.txt" to "b1\n"), "b.txt", attach = true)
        val turns = ScriptedEditorTurns(listOf(
            ScriptedEditorTurns.Turn(tool = args("tool_title" to "e", "path" to "b.txt", "old_string" to "b1", "new_string" to "B1"), name = "file_edit"),
            ScriptedEditorTurns.Turn(waitForever = true),
        ), defaultName = "file_edit")
        fx.provider = ScriptedEditorChatProvider(turns, app = "Code")
        val vm = fx.vm(detaching)
        onMain { vm.sendMessage("edit") }
        assertNotNull(waitFor(30_000) { onMain { detaching.state.senkoEditing.value }.takeIf { it } })
        assertNotNull("the second turn stalls", waitFor(30_000) { turns.requests.size.takeIf { it >= 2 } })
        onMain { vm.detach() }
        assertNotNull("the message ended", waitFor(30_000) { onMain { detaching.outcomesForTests.firstOrNull() } })
        assertFalse(onMain { detaching.state.senkoEditing.value })
        main { detaching.messageUndoCheck?.join() }
        assertEquals(EditorPanelUndo.Available, onMain { detaching.state.undo.value })
    }

    // Cards per call

    /** A relaunch (the workspace opened again on the same store) shows the same card state. */
    @Test fun cardsPersistAndRenderByToolUseId() {
        val recent = fx.project(mapOf("a.txt" to "a1\na2\n"))
        val (model, host) = fx.workspace(recent, open = listOf("a.txt"))
        val folder = fx.coordinator.appDataFolder(recent.id)
        // The fixture's host keeps cards in memory: this one is the app's own (the workspace's host, with its folder).
        val appHost = onMain { model.senko!! }
        fx.call(appHost, "file_edit", args("path" to "a.txt", "old_string" to "a2", "new_string" to "A2"), "keep-me")
        onMain { appHost.keepCard(appHost.cards.keys("keep-me").last()) }
        val card = onMain { appHost.cards.latest("keep-me")?.diff }!!
        assertEquals(CodeDiffCard.State.KEPT, card.state)
        assertNotNull(onMain { appHost.cardRecord("keep-me", "file_edit", 0) })
        assertEquals("in the project's app-data folder", recent.id.raw, folder.name)
        onMain { appHost.cards.flushForTests() }
        assertTrue(File(folder, "cards.json").isFile)
        assertNotNull(host)

        runBlocking(Dispatchers.Main) { model.close(answered = true) }
        val (again, _) = fx.workspace(recent)
        val reopened = onMain { again.senko!! }
        assertEquals("the same card after a relaunch", card, onMain { reopened.cards.latest("keep-me")?.diff })
        assertNotNull(onMain { reopened.cardRecord("keep-me", "file_edit", 0) })
    }

    /** A row whose call the store doesn't have is today's pill. */
    @Test fun missingCardFallsBackToToolBlock() {
        val (_, host) = workspace(mapOf("a.txt" to "a1\n"), attach = true)
        val vm = fx.vm(host)
        assertTrue(onMain { vm.editorHost } === host)
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "a1", "new_string" to "A1"), "known")
        assertNull("no card: today's row", onMain { host.cardRecord("unknown", "file_edit", 0) })
        assertNull("a read has no card", onMain { host.cardRecord("r-read", "file_read", 0) })
        assertNull("another tool name with the same id", onMain { host.cardRecord("known", "file_read", 0) })
        assertNotNull(onMain { host.cardRecord("known", "file_edit", 0) })
    }

    /** Another chat's rows, and the Code chat's once its project closed, are today's rows. */
    @Test fun noHostNoCards() {
        val (model, host) = workspace(mapOf("a.txt" to "a1\n"), attach = true)
        val vm = fx.vm(host)
        assertTrue("the Code host draws cards", onMain { vm.editorHost } is EditorToolCards)
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "a1", "new_string" to "A1"), "known")
        assertNotNull(onMain { host.cardRecord("known", "file_edit", 0) })
        runBlocking(Dispatchers.Main) { model.close(answered = true) }
        onMain { host.workspaceClosed() }
        assertTrue(onMain { host.isClosed })
        assertNull("the project closed: today's row", onMain { host.cardRecord("known", "file_edit", 0) })
        // No other editor host implements the cards (Docs, Sheets, Slides, Photos, Videos stay as they were).
        assertFalse(com.usesenko.app.office.docs.ask.DocsEditorHost::class.java.interfaces.contains(EditorToolCards::class.java))
    }

    /** Approvals: the card's answer binds to the request it shows; a stale or second tap does nothing. */
    @Test fun approvalAnswerBindsToItsRequest() {
        val (_, host) = workspace(mapOf("a.txt" to "a1\n"))
        val request = CodeApprovalRequest("d1", CodeApprovalRequest.Kind.DeleteFile("a.txt"), "a.txt", cardId = "k1")
        val stale = CodeApprovalRequest("d0", CodeApprovalRequest.Kind.DeleteFile("a.txt"), "a.txt", cardId = "k0")
        val asked = runBlocking(Dispatchers.Main) {
            val call = async { host.agentTools.ask(request) }
            withTimeout(5_000) { while (host.agentTools.broker.current.value != request) kotlinx.coroutines.delay(20) }
            assertEquals(CodeApprovalCard(request, null), host.cards.record("k1")?.approval)
            host.answer(stale, allow = true)
            assertEquals("an earlier card's tap does nothing", request, host.agentTools.broker.current.value)
            host.answer(request, allow = false)
            host.answer(request, allow = true)
            withTimeout(5_000) { call.await() }
        }
        assertFalse("the first answer counts; the second tap does nothing", asked)
        assertEquals(false, onMain { host.cards.record("k1")?.approval?.decision })
    }

    // Single-shot

    /** Two Accepts at once (the card and the editor bar): one application, the card says Accepted. */
    @Test fun acceptIsSingleShot() {
        val (model, host) = workspace(mapOf("a.txt" to "one\ntwo\n"), "a.txt")
        val b = buffer(model, "a.txt")
        type(host, b, "x", line = 0)
        // new contains old: a second application would match again.
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "two", "new_string" to "two two"), "e1")
        val id = onMain { host.pending.all.first().id }
        var second: CodePendingSuggestions.Outcome? = null
        onMain {
            host.agentTools.beforeSaveForTests = {
                if (second == null) {
                    second = host.pending.accept(id)
                    host.pending.reject(id)
                }
            }
        }
        var first: CodePendingSuggestions.Outcome? = null
        main { first = host.pending.accept(id) }
        assertTrue("the first Accept applies: $first", first is CodePendingSuggestions.Outcome.Applied)
        assertEquals("the second tap does nothing", CodePendingSuggestions.Outcome.Ignored, second)
        assertEquals("applied once", "xone\ntwo two\n", text(host, b))
        assertEquals(CodeDiffCard.State.ACCEPTED, onMain { host.cards.record(host.cards.keys("e1").first())?.diff?.state })
    }

    /** Two Undos at once: the file is taken back once, and the card says Undone (not refused); the panel's Undo can't run twice either. */
    @Test fun undoIsSingleShot() {
        val (model, host) = workspace(mapOf("a.txt" to "a1\na2\n"), "a.txt")
        val b = buffer(model, "a.txt")
        fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "a2", "new_string" to "A2"), "e1")
        val k = key(host, "e1")
        main { listOf(launchUndo(host, k), launchUndo(host, k)).forEach { it.join() } }
        assertEquals("a1\na2\n", text(host, b))
        assertEquals(CodeDiffCard.State.UNDONE, onMain { host.cards.record(k)?.diff?.state })
        message(host, Triple("file_edit", args("path" to "a.txt", "old_string" to "a1", "new_string" to "A1"), "e2"))
        val r = revision(host, b)
        main { listOf(kotlinx.coroutines.GlobalScope.launch(Dispatchers.Main) { host.undoMessage() },
            kotlinx.coroutines.GlobalScope.launch(Dispatchers.Main) { host.undoMessage() }).forEach { it.join() } }
        assertEquals("a1\na2\n", text(host, b))
        assertEquals("one write", r + 1, revision(host, b))
        assertEquals(EditorPanelUndo.None, onMain { host.state.undo.value })
    }

    @OptIn(kotlinx.coroutines.DelicateCoroutinesApi::class)
    private fun launchUndo(host: CodeEditorHost, key: String) = kotlinx.coroutines.GlobalScope.launch(Dispatchers.Main) { host.undoCard(key) }

    // The project's first chat

    /**
     * A new project's first conversation starts on a draft chat id and is saved under another. Its cards, the Undo they
     * offer and a waiting suggestion all survive the chat letting go and attaching again (the app going to the background
     * and back), and still work.
     */
    @Test fun draftChatCardsSurviveReattach() {
        val (model, host, recent) = workspace(mapOf("a.txt" to "one\ntwo\n", "b.txt" to "b1\n"), "a.txt", attach = true)
        val a = buffer(model, "a.txt")
        val vm = fx.vm(host)
        assertTrue("a new project's chat starts as a draft", onMain { vm.sessionId }.startsWith("__new__"))
        type(host, a, "x", line = 0)
        fx.provider = ScriptedEditorChatProvider(ScriptedEditorTurns(listOf(
            ScriptedEditorTurns.Turn(tool = args("tool_title" to "e", "path" to "b.txt", "old_string" to "b1", "new_string" to "B1"), name = "file_edit"),
            ScriptedEditorTurns.Turn(tool = args("tool_title" to "e", "path" to "a.txt", "old_string" to "two", "new_string" to "TWO"), name = "file_edit"),
            ScriptedEditorTurns.Turn("done"),
        ), defaultName = "file_edit"), app = "Code")
        onMain { vm.sendMessage("edit both") }
        fx.awaitIdle(vm)
        assertEquals(CodeDiffCard.State.APPLIED, diff(host, "call-0")?.state)
        assertEquals(CodeDiffCard.State.PENDING, diff(host, "call-1")?.state)
        assertEquals(1, onMain { host.pending.all.size })

        // The chat lets go and attaches again (on the saved conversation now).
        onMain { host.chat.close() }
        runBlocking(Dispatchers.Main) { host.attach() }
        assertNotNull(waitFor(20_000) { onMain { host.chat.vm.value } })
        assertNotNull("the diff card is still there", onMain { host.cardRecord("call-0", "file_edit", 0) })
        assertNotNull("the waiting card is still there", onMain { host.cardRecord("call-1", "file_edit", 0) })
        assertEquals("the suggestion still waits", 1, onMain { host.pending.all.size })

        // And both still work.
        undoCard(host, key(host, "call-0"))
        assertEquals(CodeDiffCard.State.UNDONE, diff(host, "call-0")?.state)
        assertEquals("b1\n", fx.text(recent, "b.txt"))
        val id = onMain { host.pending.all.first().id }
        var outcome: CodePendingSuggestions.Outcome? = null
        main { outcome = host.pending.accept(id) }
        assertTrue("$outcome", outcome is CodePendingSuggestions.Outcome.Applied)
        assertEquals("xone\nTWO\n", text(host, a))
    }

    // Keyed per call by the host

    /**
     * Two calls in different turns with the same provider id (`call_0`, as llama.cpp-style servers send): each row keeps its
     * own card, and the older row never shows the newer call's live Allow/Deny.
     */
    @Test fun repeatedProviderIdsKeepTheirOwnCards() {
        val (_, host, recent) = workspace(mapOf("a.txt" to "a1\n", "b.txt" to "b1\n"))
        val edit = fx.call(host, "file_edit", args("path" to "a.txt", "old_string" to "a1", "new_string" to "A1"), "call_0")
        assertTrue(edit.text, edit.success)
        // A later turn: the same id, an edit row, then a delete that waits for the person.
        fx.call(host, "file_edit", args("path" to "b.txt", "old_string" to "b1", "new_string" to "B1"), "call_0")
        val asking = Thread { fx.call(host, "file_delete", args("path" to "b.txt"), "call_0") }.apply { start() }
        val current = waitFor(10_000) { onMain { host.agentTools.broker.current.value } } ?: throw AssertionError("nothing asked")
        val older = onMain { host.cardRecord("call_0", "file_edit", 1) }!!.second
        val newer = onMain { host.cardRecord("call_0", "file_edit", 0) }!!.second
        val delete = onMain { host.cardRecord("call_0", "file_delete", 0) }!!.second
        assertEquals("the old row keeps its own diff card", "a.txt", older.diff?.path)
        assertEquals("b.txt", newer.diff?.path)
        assertNull("and never shows the new request", older.approval)
        assertEquals("the answer binds to the new row's request", current, delete.approval?.request)
        val key = current.cardId ?: throw AssertionError("requests carry the host's card key")
        assertNotEquals("call_0", key)
        onMain { host.answer(current, allow = false) }
        asking.join(10_000)
        assertEquals(false, onMain { host.cards.record(key)?.approval?.decision })
        assertEquals("B1\n", fx.text(recent, "b.txt"))
    }
}
