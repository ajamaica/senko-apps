package com.usesenko.app.decks.ask

import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorChatKeyboard
import com.usesenko.app.ui.editor.panel.EditorChatPanelId
import com.usesenko.app.ui.editor.panel.EditorChatSettings
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Ask Senko's panel on the open deck (phase 3 Task 8; the old SlidesAskCardTest's place, iOS twin SlidesAskPanelTests): one
 * host and chat per deck, kept across close and reopen (the history comes back) and held strongly while the chat holds it
 * weakly; the chip waits while the chat answers; and every way out (Done, another deck, the editor going, the app going
 * to the background) squashes the message into one step and lets go of the deck, past the bound too.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SlidesAskPanelTest {
    private val bound = 500L

    private fun TestScope.panel() = SlidesAskPanel(backgroundScope, stopBoundMs = bound)

    private fun TestScope.maker(deck: FakeSlidesAskHost): () -> SlidesEditorHost =
        { SlidesEditorHost(deck, deck.deckID.orEmpty(), ScriptedSlidesImageGenerator(), backgroundScope) }

    private fun vm(streaming: Boolean = false): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "agentHistory", mutableListOf<Any>())
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(streaming))
        ChatVmHarness.set(vm, "sessionId", "session-1")
        ChatVmHarness.set(vm, "realSessionId", "session-1")
        return vm
    }

    private fun addArgs(text: String) = JSONObject().put("action", "edit")
        .put("commands", """[{"id":"insert.textBox","params":{"text":"$text","rect":[40,40,300,50]}}]""").toString()

    /** A message that lands [texts] and is still running: the host holds the deck. */
    private fun TestScope.editing(host: SlidesEditorHost, vararg texts: String) {
        host.beginMessage()
        for (text in texts) backgroundScope.launch { host.handle(SlidesAsk.TOOL_NAME, addArgs(text)) }
        runCurrent()
    }

    private fun FakeSlidesAskHost.withSelection() = apply {
        box("Title")
        selected = listOf(slides[0][0].getLong("id"))
    }

    @Test fun reopeningOnTheSameDeckKeepsTheHostAndTheChat() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        assertTrue(panel.open("A", withSelection = false, maker(deck)))
        val host = panel.host!!
        val session = panel.session!!
        assertTrue(panel.isOpen)
        val chat = vm()
        session.open(chat)
        assertSame("the chat runs on the panel's host, which the panel holds", panel.host, chat.editorHost)
        panel.close()
        assertFalse(panel.isOpen)
        assertFalse("closing detaches the chat", session.isOpen.value)
        assertNull(chat.editorHost)
        assertSame("the host stays for the reopened panel", host, panel.host)
        panel.open("A", withSelection = false, maker(deck))
        assertSame(host, panel.host)
        assertSame("the same session, so the same chat and its earlier messages", session, panel.session)
        assertTrue(panel.isOpen)
    }

    @Test fun noOpenDeckOpensNothing() = runTest {
        val panel = panel()
        assertFalse(panel.open("A", withSelection = false) { null })
        assertFalse(panel.isOpen)
        assertNull(panel.host)
    }

    @Test fun hidingKeepsTheChatAttached() = runTest {
        val panel = panel()
        panel.open("A", withSelection = false, maker(FakeSlidesAskHost("A")))
        val chat = vm()
        panel.session!!.open(chat)
        panel.hide()
        assertFalse(panel.isOpen)
        assertTrue("Aa took the room, the chat stays", panel.session!!.isOpen.value)
        assertSame(panel.host, chat.editorHost)
    }

    /** EditorAskPanel.minimize: the panel goes, its chat stays attached (a running message goes on) and it says so. */
    @Test fun minimizingKeepsTheChatAndTheHost() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val host = panel.host!!
        val session = panel.session!!
        val chat = vm(streaming = true)
        session.open(chat)
        panel.minimize()
        assertFalse(panel.isOpen)
        assertTrue(panel.isMinimized)
        assertTrue("the chat stays attached, so the message goes on", session.isOpen.value)
        assertTrue("still answering", panel.processing)
        assertSame(host, panel.host)
        assertSame(session, panel.session)
        assertSame(host, chat.editorHost)
        panel.open("A", withSelection = false, maker(deck))
        assertTrue(panel.isOpen)
        assertFalse("Ask Senko brings it back", panel.isMinimized)
        assertSame("the same host and chat", host, panel.host)
        assertSame(session, panel.session)
    }

    @Test fun minimizingWhenClosedDoesNothing() = runTest {
        val panel = panel()
        panel.minimize()
        assertFalse(panel.isMinimized)
        panel.open("A", withSelection = false, maker(FakeSlidesAskHost("A")))
        panel.close()
        panel.minimize()
        assertFalse("closed: nothing to minimize", panel.isMinimized)
        assertFalse(panel.isOpen)
    }

    @Test fun everyOtherWayOutClearsMinimized() = runTest {
        val panel = panel()
        val deck = FakeSlidesAskHost("A")
        fun minimized() {
            panel.open("A", withSelection = false, maker(deck))
            panel.session!!.open(vm())
            panel.minimize()
            assertTrue(panel.isMinimized)
        }
        minimized(); panel.close()
        assertFalse("close", panel.isMinimized)
        assertFalse("close detaches the chat", panel.session!!.isOpen.value)
        minimized(); panel.hide()
        assertFalse("a side pane's hide is not minimized", panel.isMinimized)
        minimized(); panel.closed()
        assertFalse("closed", panel.isMinimized)
        minimized(); panel.backgrounded()
        assertFalse("backgrounded", panel.isMinimized)
        minimized(); panel.forget()
        assertFalse("forget", panel.isMinimized)
        minimized(); panel.drop()
        assertFalse("drop", panel.isMinimized)
        minimized()
        backgroundScope.launch { panel.stopForClose() }
        runCurrent()
        assertFalse("Done", panel.isMinimized)
    }

    @Test fun theChipWaitsWhileTheChatAnswers() = runTest {
        val deck = FakeSlidesAskHost("A").withSelection()
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val streaming = MutableStateFlow(true)
        val chat = vm()
        ChatVmHarness.set(chat, "_isStreaming", streaming)
        panel.session!!.open(chat)
        panel.open("A", withSelection = true, maker(deck))
        assertNull("a running message keeps the chip it was sent with", panel.host!!.state.chip.value)
        streaming.value = false
        panel.open("A", withSelection = true, maker(deck))
        assertEquals("Text Box 1 · Slide 1", panel.host!!.state.chip.value?.label)
        panel.open("A", withSelection = false, maker(deck))
        assertNull("the top bar and the ribbon open with no chip", panel.host!!.state.chip.value)
    }

    @Test fun deckChangesReachThePanel() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        assertEquals("Slide 1 of 1", panel.host!!.state.contextLine.value)
        deck.slides += mutableListOf<JSONObject>()
        panel.deckChanged()
        assertEquals("Slide 1 of 2", panel.host!!.state.contextLine.value)
    }

    @Test fun anotherDeckDropsTheOldHost() = runTest {
        val a = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(a))
        val first = panel.host!!
        val firstSession = panel.session!!
        firstSession.open(vm())
        panel.open("B", withSelection = false, maker(FakeSlidesAskHost("B")))
        assertNotSame(first, panel.host)
        assertNotSame(firstSession, panel.session)
        assertFalse("the old deck's chat closed", firstSession.isOpen.value)
        runCurrent()
        assertTrue("the old host never holds a deck again", first.detached)
    }

    /** Done mid-message: the chat ends the message STOPPED, the host squashes and lets go, then it is abandoned. */
    @Test fun doneMidMessageSquashesThenLetsGo() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val host = panel.host!!
        editing(host, "One", "Two")
        assertTrue(deck.holding)
        var done = false
        backgroundScope.launch { panel.stopForClose(); done = true }
        runCurrent()
        assertFalse("back() waits for the message to end", done)
        host.endMessage(EditorMessageOutcome.STOPPED)
        advanceTimeBy(100)
        runCurrent()
        assertTrue(done)
        assertFalse(deck.holding)
        assertEquals("one step for the message", listOf("Senko edit"), deck.undoLabels)
        assertTrue(host.detached)
        assertFalse(panel.isOpen)
        panel.forget()
        assertNull(panel.host)
    }

    /** Past the bound (a tool that outlives Stop) the host is made to let go, still as one step. */
    @Test fun doneLetsGoPastTheBound() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val host = panel.host!!
        editing(host, "One", "Two")
        var done = false
        backgroundScope.launch { panel.stopForClose(); done = true }
        advanceTimeBy(bound - 50)
        runCurrent()
        assertFalse(done)
        assertTrue(deck.holding)
        advanceTimeBy(200)
        runCurrent()
        assertTrue(done)
        assertFalse("abandoned: the deck is free", deck.holding)
        assertEquals(listOf("Senko edit"), deck.undoLabels)
        host.endMessage(EditorMessageOutcome.STOPPED)
        runCurrent()
        assertFalse("the late end changes nothing", deck.holding)
        assertEquals(listOf("Senko edit"), deck.undoLabels)
    }

    /** The editor goes without Done: the panel drops, and the host still squashes and lets go. */
    @Test fun droppingSquashesAndAbandons() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val host = panel.host!!
        editing(host, "One")
        panel.drop()
        assertNull(panel.host)
        assertNull(panel.session)
        host.endMessage(EditorMessageOutcome.STOPPED)
        advanceTimeBy(100)
        runCurrent()
        assertFalse(deck.holding)
        assertEquals(listOf("Senko edit"), deck.undoLabels)
        assertTrue(host.detached)
    }

    /** The app goes to the background: Stop, one step, and the host stays so the reopened panel offers Undo. */
    @Test fun backgroundingStopsAndKeepsTheHost() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val host = panel.host!!
        val chat = vm()
        panel.session!!.open(chat)
        editing(host, "One", "Two")
        panel.backgrounded()
        assertFalse(panel.isOpen)
        assertNull("the chat closed", chat.editorHost)
        host.endMessage(EditorMessageOutcome.STOPPED)
        advanceTimeBy(100)
        runCurrent()
        assertFalse(deck.holding)
        assertEquals(listOf("Senko edit"), deck.undoLabels)
        assertSame(host, panel.host)
        assertFalse(host.detached)
        panel.open("A", withSelection = false, maker(deck))
        assertSame(host, panel.host)
        assertTrue("the reopened panel offers the message's Undo", host.canUndo)
    }

    @Test fun backgroundingPastTheBoundDropsTheHost() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val host = panel.host!!
        editing(host, "One")
        panel.backgrounded()
        advanceTimeBy(bound + 100)
        runCurrent()
        assertFalse(deck.holding)
        assertTrue(host.detached)
        assertNull(panel.host)
        assertTrue("a new host for the next open", panel.open("A", withSelection = false, maker(deck)))
        assertNotNull(panel.host)
        assertNotSame(host, panel.host)
    }

    /**
     * Task 8 fix round 1 (review minor 1): back from the background within the bound, the panel reopened and a new message
     * holds the deck: the old background stop leaves it alone; its own end squashes and releases.
     */
    @Test fun aReopenWithinTheBoundKeepsTheNewMessage() = runTest {
        val deck = FakeSlidesAskHost("A")
        val panel = panel()
        panel.open("A", withSelection = false, maker(deck))
        val host = panel.host!!
        editing(host, "One")
        panel.backgrounded()
        host.endMessage(EditorMessageOutcome.STOPPED)
        runCurrent()
        panel.open("A", withSelection = false, maker(deck))
        editing(host, "Two")
        assertTrue("the new message holds the deck", deck.holding)
        advanceTimeBy(bound + 100)
        runCurrent()
        assertFalse("not abandoned", host.detached)
        assertSame(host, panel.host)
        assertTrue(panel.isOpen)
        assertTrue(deck.holding)
        host.endMessage(EditorMessageOutcome.COMPLETED)
        runCurrent()
        assertFalse(deck.holding)
        assertEquals(listOf("Senko edit", "Senko edit"), deck.undoLabels)
    }

    @Test fun theNoModelErrorOffersSettings() {
        val noProvider = "No provider configured"
        assertTrue(EditorChatSettings.needsSetup(noProvider, noProvider))
        assertFalse(EditorChatSettings.needsSetup("The network went away.", noProvider))
        assertFalse(EditorChatSettings.needsSetup(null, noProvider))
        assertEquals("slides.ask.settings", EditorChatPanelId.SETTINGS.tag("slides.ask"))
        assertEquals("senko://settings/providers", EditorChatSettings.URI)
    }

    /**
     * The panel collapsing for Senko's first edit puts the keyboard away, unless a follow-up is being typed; short of room
     * it always goes (iOS twin: testSenkosEditPutsTheKeyboardAwayUnlessAFollowUpIsTyped).
     */
    @Test fun theKeyboardGoesUnlessAFollowUpIsTyped() {
        assertTrue(EditorChatKeyboard.dismissesOnEdit(""))
        assertTrue(EditorChatKeyboard.dismissesOnEdit("  \n"))
        assertFalse(EditorChatKeyboard.dismissesOnEdit("and make it red"))
        assertFalse(EditorChatKeyboard.dismissesOnEdit("and make it red", shortOfRoom = false))
        assertTrue(EditorChatKeyboard.dismissesOnEdit("and make it red", shortOfRoom = true))
        assertTrue(EditorChatKeyboard.dismissesOnEdit("", shortOfRoom = true))
    }
}
