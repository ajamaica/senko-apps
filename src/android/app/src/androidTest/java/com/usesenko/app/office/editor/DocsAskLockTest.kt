package com.usesenko.app.office.editor

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeOpenDocuments
import com.usesenko.app.office.core.DocsCoreException
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.docs.ask.DocsAsk
import com.usesenko.app.office.docs.ask.DocsDocumentId
import com.usesenko.app.office.docs.ask.DocsEditorHost
import com.usesenko.app.office.docs.ask.ModelDocsAskHost
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.sandbox.offload.DocsOffloadHandler
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Ask Senko's editor lock on the real Docs editor (phase 5 Task 5): OfficeEditorModel and WordCraft's session under
 * DocsEditorHost (ModelDocsAskHost). One message is one "Senko Edit" step that the panel's Undo takes back; while Senko
 * holds the document the user's typing, formatting, Undo and Redo, paste, delete and Use the File's Version are refused
 * and selecting and find are not; a write that isn't the holder's is refused busy; an outside change waits for the hold;
 * a hold nobody owns is let go at close; and the shell's `senko-docs` from the holder's chat is routed to the host. The
 * host's own rules are DocsEditorHostTest's (JVM). Main thread. iOS mirror: DocsEditorHostTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class DocsAskLockTest {
    private lateinit var support: OfficeEditorTestSupport
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val opened = mutableListOf<OfficeEditorModel>()

    @Before fun setUp() {
        support = OfficeEditorTestSupport("docs-ask-lock-test")
    }

    @After fun tearDown() {
        InstrumentationRegistry.getInstrumentation().runOnMainSync { opened.forEach(OfficeOpenDocuments::unregister) }
        scope.cancel()
        support.release()
    }

    private suspend fun open(markdown: String): OfficeEditorModel =
        support.openOnWordCraft(markdown).also { OfficeOpenDocuments.register(it); opened += it }

    private fun host(model: OfficeEditorModel) =
        DocsEditorHost(ModelDocsAskHost(model), DocsDocumentId.id(model.session.target), scope, editAllowed = { true }).also { it.chatSessionID = { CHAT } }

    private suspend fun DocsEditorHost.call(args: JSONObject) = handle(DocsAsk.TOOL_NAME, args.toString())

    private suspend fun DocsEditorHost.outlineIds(): List<String> {
        val blocks = JSONObject(call(JSONObject().put("action", "outline")).text).getJSONArray("blocks")
        return List(blocks.length()) { blocks.getJSONObject(it).getString("id") }
    }

    private suspend fun onDisk(file: File): String = DocsEngine.open(file.name, file.readBytes()).use { it.markdown() }

    private suspend fun DocsCanvasSession.text(): String = queued { it.markdown() }

    @Test fun aMessageIsOneSenkoEditStepThePanelUndoTakesBack() = runBlocking(Dispatchers.Main) {
        val model = open("One\n\nTwo")
        val file = model.session.target
        val host = host(model)
        val id = DocsDocumentId.stored(file)
        assertEquals("the host gave the document its id", host.documentId, id)
        val before = model.shownMarkdown()
        host.beginMessage()
        val ids = host.outlineIds()
        val edit = host.call(JSONObject().put("action", "edit").put("ops", """[{"op":"replace","id":"${ids[1]}","markdown":"Dos"}]"""))
        assertTrue(edit.text, edit.success)
        assertTrue("held", model.askHolding && host.holding)
        val append = host.call(JSONObject().put("action", "append").put("markdown", "Three"))
        assertTrue(append.text, append.success)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        assertFalse(model.askHolding)
        assertNull("no banner for the panel's writes", model.agentUpdate)
        assertEquals(DocumentSession.SaveState.Saved, model.session.state)
        val saved = onDisk(file)
        assertTrue("the file has Senko's edits: $saved", saved.contains("Dos") && saved.contains("Three"))
        assertEquals("the id is kept on Senko's writes and the save", id, DocsDocumentId.stored(file))
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
        host.undo()
        assertEquals("one Undo takes the whole message back", before, model.shownMarkdown())
    }

    @Test fun theLockRefusesTheUsersChangesAndKeepsSelectingAndFind() = runBlocking(Dispatchers.Main) {
        val model = open("One\n\nTwo")
        val canvas = model.wordcraft!!
        model.selectInBlock(0, 3, 3)
        model.typeOnWordCraft(" typed")
        val owner = Any()
        assertTrue(model.holdForAsk(owner))
        assertFalse("one holder at a time", model.holdForAsk(Any()))
        val held = model.shownMarkdown()
        model.typeOnWordCraft("x")
        canvas.backspace()
        canvas.paste(DocsCanvasSession.Clipboard(text = "pasted"))
        model.setColor("C00000")
        model.applyStyle("Heading1")
        model.findQuery = "One"
        model.replaceAll("Uno")
        assertFalse(model.canPerform(OfficeCommand.BOLD))
        assertFalse("R3: no Undo below the mark", model.canPerform(OfficeCommand.UNDO))
        model.undo()
        canvas.perform(OfficeCommand.UNDO)
        canvas.idle()
        assertEquals("nothing the user asked for landed", held, model.shownMarkdown())
        assertTrue("select all is allowed", model.canPerform(OfficeCommand.SELECT_ALL))
        assertTrue("find is allowed", model.canPerform(OfficeCommand.FIND))
        model.selectInBlock(1, 0, 3)
        assertFalse("selecting works", canvas.isCollapsed)
        // A write that isn't the holder's is refused, at the editor's session and inside WordCraft's step.
        val refused = runCatching { model.coreSession!!.appendAgentMarkdown("Other chat") {} }.exceptionOrNull() as DocsCoreException
        assertEquals("busy", refused.code)
        val inStep = runCatching { canvas.agentAppend("Not mine", beforeWrite = {}, write = {}) }.exceptionOrNull() as DocsCoreException
        assertEquals("busy", inStep.code)
        val stranger = runCatching { model.askStep(Any()) { it.historyMark() } }.exceptionOrNull() as DocsCoreException
        assertEquals("only the holder's steps run", "busy", stranger.code)
        assertFalse("delete waits", model.deleteDocument())
        assertEquals(OfficeEditorModel.ASK_BUSY_MESSAGE, model.errorMessage)
        assertTrue(model.session.target.exists())
        assertFalse("close waits for the hold", model.close())
        model.releaseAsk(Any())
        assertTrue("only the holder lets go", model.askHolding)
        model.releaseAsk(owner)
        assertFalse(model.askHolding)
        model.selectInBlock(0, 3, 3)
        model.typeOnWordCraft("!")
        assertTrue("typing works again", model.shownMarkdown().contains("One!"))
    }

    @Test fun anOutsideChangeWaitsForTheHold() = runBlocking(Dispatchers.Main) {
        val model = open("One")
        val file = model.session.target
        val owner = Any()
        assertTrue(model.holdForAsk(owner))
        file.writeBytes(OfficeTestAssets.docx("Theirs"))
        file.setLastModified(System.currentTimeMillis() + 5_000)
        assertTrue(model.session.fileChangedOutside)
        model.checkForExternalChange()
        model.takeTheirs()
        assertEquals(OfficeEditorModel.ASK_BUSY_MESSAGE, model.errorMessage)
        assertTrue("no reload under the message", model.shownMarkdown().contains("One"))
        model.releaseAsk(owner)
        model.wordcraft!!.idle()
        assertTrue("checked once the hold ended: reloaded", model.shownMarkdown().contains("Theirs"))
    }

    /** Final review I2: Rename would save mid-message and move the file under Senko's queued steps: refused while held. */
    @Test fun renameWaitsForTheHold() = runBlocking(Dispatchers.Main) {
        val model = open("One")
        val file = model.session.target
        val owner = Any()
        assertTrue(model.holdForAsk(owner))
        model.rename("Renamed")
        assertEquals(OfficeEditorModel.ASK_BUSY_MESSAGE, model.errorMessage)
        assertTrue("the file stays", file.exists())
        assertEquals(file, model.session.target)
        assertTrue("still held", model.askHolding)
        model.releaseAsk(owner)
        model.errorMessage = null
        model.rename("Renamed")
        assertNull(model.errorMessage)
        assertEquals("Renamed", model.title)
        assertFalse(file.exists())
    }

    /**
     * Final review I1 on the real editor: a reload starts WordCraft's revision over, and the user's typing can bring it back
     * to the squash's revision. The panel's Undo stays off: it would take the user's typing.
     */
    @Test fun thePanelUndoIsOffAfterAReloadAtTheSameRevision() = runBlocking(Dispatchers.Main) {
        val model = open("One\n\nTwo")
        val file = model.session.target
        val host = host(model)
        host.beginMessage()
        val ids = host.outlineIds()
        assertTrue(host.call(JSONObject().put("action", "edit").put("ops", """[{"op":"replace","id":"${ids[1]}","markdown":"Dos"}]""")).success)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        val after = host.revisionAfter!!
        assertTrue(host.canUndo)
        file.writeBytes(OfficeTestAssets.docx("Theirs"))
        file.setLastModified(System.currentTimeMillis() + 5_000)
        model.checkForExternalChange()
        val canvas = model.wordcraft!!
        canvas.idle()
        assertTrue("reloaded", model.shownMarkdown().contains("Theirs"))
        model.selectInBlock(0, 6, 6)
        while (canvas.revision < after) model.typeOnWordCraft("x")
        assertEquals("the user's typing brought the revision back to the squash's", after, canvas.revision)
        assertFalse("no panel Undo after a reload", host.canUndo)
        host.documentChanged()
        assertFalse(host.state.undo.value == EditorPanelUndo.Available)
        val typed = model.shownMarkdown()
        host.undo()
        assertEquals("the user's typing stays", typed, model.shownMarkdown())
    }

    /**
     * Final review M3: the hold went out of the queue (abandon, a release elsewhere) while the history was marked: the
     * squash is refused, and the unmark still drops the mark, so no stale mark is left in WordCraft.
     */
    @Test fun anUnmarkAfterTheHoldWentStillDropsTheMark() = runBlocking(Dispatchers.Main) {
        val model = open("One\n\nTwo")
        val host = host(model)
        host.beginMessage()
        val ids = host.outlineIds()
        assertTrue(host.call(JSONObject().put("action", "edit").put("ops", """[{"op":"replace","id":"${ids[0]}","markdown":"Uno"}]""")).success)
        assertTrue(model.askHolding)
        model.releaseAsk(host)
        assertFalse(model.askHolding)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        val squash = runCatching { model.wordcraft!!.historySquash() }.exceptionOrNull()
        assertTrue("no mark left to squash: ${squash ?: "squashed"}", squash is DocsEngine.BridgeException)
    }

    @Test fun aHoldNobodyOwnsIsLetGoAtClose() = runBlocking(Dispatchers.Main) {
        val model = open("One")
        var owner: Any? = Any()
        assertTrue(model.holdForAsk(owner!!))
        @Suppress("UNUSED_VALUE")
        owner = null
        repeat(5) {
            Runtime.getRuntime().gc()
            System.runFinalization()
        }
        assertTrue(model.closeStoppingAsk(boundMs = 100))
        assertFalse(model.askHolding)
    }

    /** Made as the panel makes it, holding after one edit, then dropped without abandon: only a weak reference comes back. */
    private suspend fun droppedHolder(model: OfficeEditorModel): java.lang.ref.WeakReference<DocsEditorHost> {
        val host = DocsEditorHost.forOpenDocument(model, scope, editAllowed = { true })!!
        host.chatSessionID = { CHAT }
        host.beginMessage()
        val ids = host.outlineIds()
        assertTrue(host.call(JSONObject().put("action", "edit").put("ops", """[{"op":"replace","id":"${ids[0]}","markdown":"Uno"}]""")).success)
        assertTrue(model.askHolding)
        return java.lang.ref.WeakReference(host)
    }

    /**
     * Fix round 1 (I1): a host from forOpenDocument dropped mid-message without abandon isn't kept alive by its observer,
     * so the editor's weak owner clears and releaseOrphanedAsk squashes what landed into one step and lets go.
     */
    @Test fun aHostDroppedWithoutAbandonIsLetGoByTheEditor() = runBlocking(Dispatchers.Main) {
        val model = open("One\n\nTwo")
        val before = model.shownMarkdown()
        val ref = droppedHolder(model)
        kotlinx.coroutines.delay(1)
        var cleared = false
        repeat(50) {
            if (!cleared) {
                Runtime.getRuntime().gc()
                System.runFinalization()
                cleared = ref.get() == null
                if (!cleared) Thread.sleep(20)
            }
        }
        assertTrue("nothing keeps the dropped host", cleared)
        model.releaseOrphanedAsk()
        assertFalse("the hold is let go", model.askHolding)
        assertTrue(model.shownMarkdown().contains("Uno"))
        assertEquals(DocumentSession.SaveState.Saved, model.session.state)
        model.undo()
        model.wordcraft!!.idle()
        assertEquals("the message squashed into one step", before, model.shownMarkdown())
    }

    @Test fun senkoDocsFromTheHoldersChatIsRoutedToItsHost() = runBlocking(Dispatchers.Main) {
        val model = open("One")
        val file = model.session.target
        val host = host(model)
        val handler = DocsOffloadHandler(
            InstrumentationRegistry.getInstrumentation().targetContext,
            documents = { support.store.root.parentFile!!.canonicalFile to support.store.root.name },
        )
        assertSame("no message: the editor", model, handler.environment(CHAT).openDocument(file))
        host.beginMessage()
        assertSame("the holder's chat: its host", host, handler.environment(CHAT).openDocument(file))
        assertSame("another chat: the editor (busy while held)", model, handler.environment("other-chat").openDocument(file))
        assertSame("the terminal: the editor", model, handler.environment(null).openDocument(file))
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        assertSame(model, handler.environment(CHAT).openDocument(file))
    }

    private companion object {
        const val CHAT = "docs-ask-chat"
    }
}
