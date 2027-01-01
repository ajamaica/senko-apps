package com.usesenko.app.office.sheets.ask

import androidx.compose.runtime.snapshots.Snapshot
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.FakeSheetsSession
import com.usesenko.app.office.sheets.SheetSaver
import com.usesenko.app.office.sheets.SheetsModel
import com.usesenko.app.office.sheets.SheetsSaves
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorPanelUndo
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Ask Senko's panel on the open spreadsheet (phase 3 Task 10; the old SheetsAskModelTest's place, Android twin of
 * SlidesAskPanelTest, iOS twin SheetsAskPanelTests) on the real Sheets model over [FakeSheetsSession]: one host and chat
 * per spreadsheet, kept across close and reopen (the history comes back) and held strongly while the chat holds it
 * weakly; the id read once, off the main thread, and passed to the host; the chip waits while the chat answers; every way
 * out (Done, the editor going, the app going to the background) lets go of the sheet, past the bound too; and the panel's
 * own edits leave the "Senko edited this sheet" note to other chats.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SheetsAskPanelTest {
    private val bound = 500L
    private val root = OfficeFixtures.temporaryDirectory()
    private val docs = File(root, "Documents")
    private val store = DocumentStore(docs)
    private var idReads = 0

    @After fun tearDown() {
        Dispatchers.resetMain()
        SheetsSaves.reset()
        root.deleteRecursively()
    }

    private fun TestScope.panel() = SheetsAskPanel(backgroundScope, stopBoundMs = bound, documentId = { idReads++; "doc-1" })

    private suspend fun TestScope.open(name: String = "Book", fake: FakeSheetsSession = FakeSheetsSession()): SheetsModel {
        Dispatchers.setMain(StandardTestDispatcher(testScheduler))
        val file = store.create(name, "original".toByteArray(), "xlsx")
        val model = SheetsModel(file, store, backgroundScope, backgroundScope, open = { _, _ -> fake }, localeJson = { "{}" })
        model.load()
        settle()
        return model
    }

    private fun TestScope.settle() {
        repeat(3) {
            Snapshot.sendApplyNotifications()
            runCurrent()
            advanceTimeBy(SheetSaver.DEFAULT_DELAY_MS + 100)
            runCurrent()
        }
        Snapshot.sendApplyNotifications()
        runCurrent()
    }

    private fun TestScope.show(panel: SheetsAskPanel, model: SheetsModel, withSelection: Boolean = false): Boolean {
        val opened = panel.open(model, withSelection) { m, id -> SheetsEditorHost(m, backgroundScope, editAllowed = { true }, documentId = id) }
        runCurrent()
        return opened
    }

    private fun vm(streaming: Boolean = false): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "agentHistory", mutableListOf<Any>())
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(streaming))
        ChatVmHarness.set(vm, "sessionId", "session-1")
        ChatVmHarness.set(vm, "realSessionId", "session-1")
        return vm
    }

    private fun set(cell: String, input: String) = JSONObject().put("action", "edit")
        .put("commands", "[{\"id\":\"cell.set\",\"params\":{\"cell\":\"$cell\",\"input\":\"$input\",\"sheet\":0}}]").toString()

    /** A message that has landed [cells] and is still running: the host holds the sheet. */
    private suspend fun TestScope.editing(host: SheetsEditorHost, vararg cells: String) {
        host.beginMessage()
        for (cell in cells) assertTrue(host.handle(SheetsAsk.TOOL_NAME, set(cell, "Senko $cell")).success)
        settle()
    }

    @Test fun reopeningKeepsTheHostAndTheChat() = runTest {
        val model = open()
        val panel = panel()
        assertTrue(show(panel, model))
        val host = panel.host!!
        val session = panel.session!!
        assertTrue(panel.isOpen)
        assertEquals("the host gets the id read for it", "doc-1", host.documentId)
        assertEquals("sheets", session.ref.kind)
        val chat = vm()
        session.open(chat)
        assertSame("the chat runs on the panel's host, which the panel holds", host, chat.editorHost)
        panel.close()
        assertFalse(panel.isOpen)
        assertFalse("closing detaches the chat", session.isOpen.value)
        assertNull(chat.editorHost)
        assertSame("the host stays for the reopened panel", host, panel.host)
        show(panel, model)
        assertSame(host, panel.host)
        assertSame("the same session, so the same chat and its earlier messages", session, panel.session)
        assertEquals("the id is read once per spreadsheet", 1, idReads)
        assertTrue(panel.isOpen)
    }

    @Test fun aSpreadsheetThatIsntOpenOpensNothing() = runTest {
        val model = open()
        model.close()
        val panel = panel()
        assertFalse(show(panel, model))
        assertFalse(panel.isOpen)
        assertNull(panel.host)
        assertEquals(0, idReads)
    }

    @Test fun closingWhileTheIdIsReadOpensNothing() = runTest {
        val model = open()
        val panel = panel()
        panel.open(model, withSelection = false) { m, id -> SheetsEditorHost(m, backgroundScope, editAllowed = { true }, documentId = id) }
        panel.close()
        runCurrent()
        assertFalse(panel.isOpen)
        assertNull(panel.host)
    }

    @Test fun hidingKeepsTheChatAttached() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val chat = vm()
        panel.session!!.open(chat)
        panel.hide()
        assertFalse(panel.isOpen)
        assertTrue("the field panel took the room, the chat stays", panel.session!!.isOpen.value)
        assertSame(panel.host, chat.editorHost)
    }

    @Test fun theChipWaitsWhileTheChatAnswers() = runTest {
        val model = open()
        model.select(1, 1)
        settle()
        val panel = panel()
        show(panel, model, withSelection = false)
        val streaming = MutableStateFlow(true)
        val chat = vm()
        ChatVmHarness.set(chat, "_isStreaming", streaming)
        panel.session!!.open(chat)
        assertTrue("a running message keeps the panel on screen", panel.busy)
        show(panel, model, withSelection = true)
        assertNull("a running message keeps the chip it was sent with", panel.host!!.state.chip.value)
        streaming.value = false
        assertFalse(panel.busy)
        show(panel, model, withSelection = true)
        assertEquals(SheetsEditorHost.askContext(model), panel.host!!.state.chip.value?.label)
        show(panel, model, withSelection = false)
        assertNull("the formula bar and the ribbon open with no chip", panel.host!!.state.chip.value)
    }

    /** The cell menu's request carries the chip; the ribbon's doesn't. */
    @Test fun theRibbonsRequestHasNoChip() = runTest {
        val model = open()
        model.requestAsk()
        assertTrue(model.askRequested && model.askWithSelection)
        model.askRequested = false
        model.requestAsk(withSelection = false)
        assertTrue(model.askRequested)
        assertFalse(model.askWithSelection)
    }

    /** Done mid-message: the chat ends the message STOPPED, the host lets go, then it is abandoned before the close. */
    @Test fun doneMidMessageWaitsThenLetsGo() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1", "A2")
        assertTrue(model.askHolding)
        assertTrue("Senko holds the sheet: the panel stays on screen", panel.busy)
        var done = false
        backgroundScope.launch { panel.stopForClose(); done = true }
        runCurrent()
        assertFalse("the close waits for the message to end", done)
        host.endMessage(EditorMessageOutcome.STOPPED)
        settle()
        assertTrue(done)
        assertFalse(model.askHolding)
        assertEquals("one Undo for the message", 2, host.undoEdits)
        assertTrue(host.detached)
        assertFalse(panel.isOpen)
    }

    /** Past the bound (a tool that outlives Stop) the host is made to let go; the late end changes nothing. */
    @Test fun doneLetsGoPastTheBound() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1", "A2")
        var done = false
        backgroundScope.launch { panel.stopForClose(); done = true }
        advanceTimeBy(bound - 50)
        runCurrent()
        assertFalse(done)
        assertTrue(model.askHolding)
        advanceTimeBy(200)
        runCurrent()
        assertTrue(done)
        assertFalse("abandoned: the sheet is free", model.askHolding)
        assertTrue(model.editable)
        assertEquals(2, host.undoEdits)
        host.endMessage(EditorMessageOutcome.STOPPED)
        host.settled()
        assertFalse("the late end changes nothing", model.askHolding)
        assertEquals(2, host.undoEdits)
    }

    /** The editor goes without Done (the activity finishing): the panel drops, and the host still lets go. */
    @Test fun droppingLetsGoAndAbandons() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1")
        val letting = panel.drop()
        assertNotNull(letting)
        assertNull(panel.host)
        assertNull(panel.session)
        host.endMessage(EditorMessageOutcome.STOPPED)
        advanceTimeBy(100)
        runCurrent()
        assertTrue(letting!!.isCompleted)
        assertFalse(model.askHolding)
        assertTrue(host.detached)
        assertNull("nothing to let go of", panel.drop())
    }

    /** The app goes to the background: Stop, and the host stays so the reopened panel offers Undo. */
    @Test fun backgroundingStopsAndKeepsTheHost() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        val chat = vm()
        panel.session!!.open(chat)
        editing(host, "A1", "A2")
        panel.backgrounded()
        assertFalse(panel.isOpen)
        assertNull("the chat closed", chat.editorHost)
        host.endMessage(EditorMessageOutcome.STOPPED)
        advanceTimeBy(100)
        settle()
        assertFalse(model.askHolding)
        assertSame(host, panel.host)
        assertFalse(host.detached)
        show(panel, model)
        assertSame(host, panel.host)
        assertTrue("the reopened panel offers the message's Undo", host.canUndo)
        assertEquals(EditorPanelUndo.Available, host.state.undo.value)
    }

    @Test fun backgroundingPastTheBoundDropsTheHost() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1")
        panel.backgrounded()
        advanceTimeBy(bound + 100)
        runCurrent()
        assertFalse(model.askHolding)
        assertTrue(host.detached)
        assertNull(panel.host)
        assertTrue("a new host for the next open", show(panel, model))
        assertNotNull(panel.host)
        assertNotSame(host, panel.host)
    }

    /** Back from the background within the bound, reopened, a new message holds the sheet: the old stop leaves it alone. */
    @Test fun aReopenWithinTheBoundKeepsTheNewMessage() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1")
        panel.backgrounded()
        host.endMessage(EditorMessageOutcome.STOPPED)
        runCurrent()
        show(panel, model)
        editing(host, "A2")
        assertTrue("the new message holds the sheet", model.askHolding)
        advanceTimeBy(bound + 100)
        runCurrent()
        assertFalse("not abandoned", host.detached)
        assertSame(host, panel.host)
        assertTrue(panel.isOpen)
        assertTrue(model.askHolding)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        assertFalse(model.askHolding)
    }

    /** The panel's edits carry its Undo, so the editor's "Senko edited this sheet" note is for other chats' edits only. */
    @Test fun thePanelsEditsLeaveTheNoteToOtherChats() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1")
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        settle()
        assertNull("no note for the panel's own edit", model.senkoEdit)
        model.agentEdit("[{\"id\":\"cell.set\",\"params\":{\"cell\":\"B1\",\"input\":\"chat\",\"sheet\":0}}]", null)
        settle()
        assertNotNull("another chat's edit still gets the note", model.senkoEdit)
    }

    /**
     * Rulings on the final review: another chat's edit while the panel's message holds the sheet still gets the note
     * (the screen shows it at the grid's top while the panel is open), and the panel's own edit never does.
     */
    @Test fun anotherChatsEditDuringTheHoldGetsTheNote() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1")
        assertTrue(model.askHolding)
        assertNull("no note for the panel's own edit", model.senkoEdit)
        model.agentEdit("[{\"id\":\"cell.set\",\"params\":{\"cell\":\"B1\",\"input\":\"chat\",\"sheet\":0}}]", null)
        settle()
        assertTrue("the panel still holds the sheet", model.askHolding && panel.isOpen)
        assertNotNull("another chat's edit during the hold gets the note", model.senkoEdit)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        settle()
        assertNotNull("the note outlives the panel's message", model.senkoEdit)
    }

    /** The UI tests' scripted chat model is set on the panel's chat only. */
    @Test fun theScriptedModelGoesOnThePanelsChat() = runTest {
        val panel = panel()
        val chat = vm()
        panel.prepareChat(chat)
        assertNull("no script: the chat's own model", chat.providerOverride)
        val provider = com.usesenko.app.ui.editor.host.ScriptedEditorChatProvider(
            com.usesenko.app.ui.editor.host.ScriptedEditorTurns.parse("[]", defaultName = SheetsAsk.TOOL_NAME), "Sheets")
        panel.scriptedProvider = provider
        panel.prepareChat(chat)
        assertSame(provider, chat.providerOverride?.invoke(null))
    }

    /** Review M6: every Undo/Redo control reads the model's one rule, which waits while Senko holds the sheet. */
    @Test fun undoAndRedoWaitWhileSenkoHoldsTheSheet() = runTest {
        val model = open()
        val panel = panel()
        show(panel, model)
        val host = panel.host!!
        editing(host, "A1")
        assertTrue("there is a step", model.canUndo)
        assertFalse("but Undo waits for the hold", model.undoEnabled)
        assertFalse(model.redoEnabled)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        host.settled()
        settle()
        assertTrue(model.undoEnabled)
    }

    /** Review M3: beside a vertical hinge the editor gives up the pane beyond it and the hinge band, in both directions. */
    @Test fun theEditorClearsTheHingeBand() {
        val hinge = 1000..1039
        assertEquals("LTR: the band and the right pane", 2000 - 1000, com.usesenko.app.office.shell.OfficeAskPlace.hingePadding(hinge, 2000, rtl = false))
        assertEquals("RTL: the left pane and the band", 1040, com.usesenko.app.office.shell.OfficeAskPlace.hingePadding(hinge, 2000, rtl = true))
    }
}
