package com.usesenko.app.ui.editor.panel

import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.FakeEditorHost
import com.usesenko.app.ui.chat.attach
import com.usesenko.app.ui.chat.editorHost
import com.usesenko.app.ui.chat.isEmbedded
import com.usesenko.app.ui.editor.host.DocumentRef
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Ask Senko panel's hold on a document chat (iOS twin: EditorChatPanelTests' session cases): open attaches the
 * editor, close detaches it once, the latest of open / close wins while the chat loads, the app (not the activity)
 * going to the background closes it, and the composer's "About:" line is added once and taken off an edited message.
 */
class EditorChatSessionTest {
    private val ref = DocumentRef("slides", "A1", "Q3")

    private fun vm(): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "agentHistory", mutableListOf<Any>())
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_promptQueue", MutableStateFlow(emptyList<com.usesenko.app.ui.chat.QueuedPrompt>()))
        ChatVmHarness.set(vm, "sessionId", "session-1")
        ChatVmHarness.set(vm, "realSessionId", "session-1")
        return vm
    }

    @Test fun openAttachesCloseDetaches() {
        val host = FakeEditorHost(documentRef = ref)
        val session = EditorChatSession(ref, host)
        val vm = vm()
        session.open(vm)
        assertSame(host, vm.editorHost)
        assertTrue(vm.isEmbedded)
        assertTrue(session.isOpen.value)
        assertSame(vm, session.vm.value)
        session.close()
        assertNull(vm.editorHost)
        assertFalse(session.isOpen.value)
    }

    @Test fun closeIsIdempotent() {
        val host = FakeEditorHost(documentRef = ref)
        val session = EditorChatSession(ref, host)
        val vm = vm()
        session.open(vm)
        session.close()
        assertEquals(1, session.closes.value)
        session.close()
        assertEquals("a second close is a no-op", 1, session.closes.value)
        assertNull(vm.editorHost)
        // Never opened: nothing to close.
        val idle = EditorChatSession(ref, host)
        idle.close()
        assertEquals(0, idle.closes.value)
    }

    @Test fun closeLeavesAnotherEditorsAttachment() {
        val host = FakeEditorHost(documentRef = ref)
        val session = EditorChatSession(ref, host)
        val vm = vm()
        session.open(vm)
        val other = FakeEditorHost(documentRef = ref)
        vm.attach(other)
        session.close()
        assertSame("only our own attachment is detached", other, vm.editorHost)
        assertEquals(1, session.closes.value)
    }

    @Test fun closeDuringLoadCancelsItAndStillCloses() = runBlocking(Dispatchers.Unconfined) {
        val host = FakeEditorHost(documentRef = ref)
        val session = EditorChatSession(ref, host)
        val vm = vm()
        val load = CompletableDeferred<ChatViewModel>()
        val opening = async(start = CoroutineStart.UNDISPATCHED) { session.open { load.await() } }
        session.close()
        assertEquals("closing a pending open is a close: the panel goes away", 1, session.closes.value)
        load.complete(vm)
        opening.await()
        assertFalse("the cancelled load doesn't attach", vm.isEmbedded)
        assertFalse(session.isOpen.value)
        assertEquals(1, session.closes.value)
    }

    @Test fun reopenDuringLoadSupersedesThePendingClose() = runBlocking(Dispatchers.Unconfined) {
        val host = FakeEditorHost(documentRef = ref)
        val session = EditorChatSession(ref, host)
        val vm = vm()
        val first = CompletableDeferred<ChatViewModel>()
        val second = CompletableDeferred<ChatViewModel>()
        val a = async(start = CoroutineStart.UNDISPATCHED) { session.open { first.await() } }
        session.close()
        val b = async(start = CoroutineStart.UNDISPATCHED) { session.open { second.await() } }
        first.complete(vm)
        a.await()
        assertFalse("the superseded open doesn't attach", vm.isEmbedded)
        second.complete(vm)
        b.await()
        assertSame("the latest open wins", host, vm.editorHost)
        assertTrue(session.isOpen.value)
        assertEquals(1, session.closes.value)
        session.close()
        assertEquals(2, session.closes.value)
        session.close()
        assertEquals(2, session.closes.value)
        yield()
    }

    private class Owner : LifecycleOwner {
        val registry = LifecycleRegistry.createUnsafe(this).apply { currentState = Lifecycle.State.RESUMED }
        override val lifecycle: Lifecycle get() = registry
        fun stop() {
            registry.handleLifecycleEvent(Lifecycle.Event.ON_PAUSE)
            registry.handleLifecycleEvent(Lifecycle.Event.ON_STOP)
        }
    }

    @Test fun appBackgroundClosesButAnActivityStopDoesNot() {
        val host = FakeEditorHost(documentRef = ref)
        val session = EditorChatSession(ref, host)
        // The editor activity stops when the panel's own camera, picker or a link's browser covers it; the app doesn't.
        val activity = Owner()
        val process = Owner()
        val unbind = session.closeOnAppBackground(process.lifecycle)
        val vm = vm()
        session.open(vm)
        activity.stop()
        assertTrue("an activity-level stop keeps the panel (attach, links)", session.isOpen.value)
        assertSame(host, vm.editorHost)
        process.stop()
        assertFalse("the app going to the background closes it", session.isOpen.value)
        assertNull(vm.editorHost)
        assertEquals(1, session.closes.value)
        unbind()
    }

    /** A chat on a draft nobody sent from yet (a project's first chat), the draft id the session hands out. */
    private fun draftVm(session: EditorChatSession, draft: String): ChatViewModel {
        val vm = vm()
        ChatVmHarness.set(vm, "sessionId", draft)
        ChatVmHarness.set(vm, "realSessionId", "")
        EditorChatSession::class.java.getDeclaredField("draftId").apply { isAccessible = true }.set(session, draft)
        return vm
    }

    /**
     * Final I1: an editor that keeps its pane across the background (Code) keeps an unsent draft's ViewModel (so the
     * composer survives the return) until it closes for good ([EditorChatSession.release]); every other editor still
     * drops it on the background close.
     */
    @Test fun backgroundKeepsAnUnsentDraftOnlyForAnEditorThatKeepsItsPane() {
        val host = FakeEditorHost(documentRef = ref)
        val process = Owner()
        val code = EditorChatSession(ref, host, keepsChatOnBackground = true)
        val draft = "draft-${java.util.UUID.randomUUID()}"
        val unbind = code.closeOnAppBackground(process.lifecycle)
        code.open(draftVm(code, draft))
        val owner = com.usesenko.app.ui.chat.ChatViewModelStore.ownerFor(draft).viewModelStore
        process.stop()
        assertFalse(code.isOpen.value)
        assertSame("the draft's ViewModel (its composer) is kept", owner, com.usesenko.app.ui.chat.ChatViewModelStore.ownerFor(draft).viewModelStore)
        code.release()
        assertFalse("the editor closing releases it", owner === com.usesenko.app.ui.chat.ChatViewModelStore.ownerFor(draft).viewModelStore)
        unbind()

        // The other editors: unchanged, the background close drops the draft.
        val other = EditorChatSession(ref, host)
        val otherProcess = Owner()
        val otherDraft = "draft-${java.util.UUID.randomUUID()}"
        val unbindOther = other.closeOnAppBackground(otherProcess.lifecycle)
        other.open(draftVm(other, otherDraft))
        val otherOwner = com.usesenko.app.ui.chat.ChatViewModelStore.ownerFor(otherDraft).viewModelStore
        otherProcess.stop()
        assertFalse(otherOwner === com.usesenko.app.ui.chat.ChatViewModelStore.ownerFor(otherDraft).viewModelStore)
        unbindOther()
        com.usesenko.app.ui.chat.ChatViewModelStore.release(otherDraft)
        com.usesenko.app.ui.chat.ChatViewModelStore.release(draft)
    }

    @Test fun aLoadCancelledWithItsPanelLeavesNothingToClose() = runBlocking(Dispatchers.Unconfined) {
        val host = FakeEditorHost(documentRef = ref)
        val session = EditorChatSession(ref, host)
        val load = CompletableDeferred<ChatViewModel>()
        val opening = async(start = CoroutineStart.UNDISPATCHED) { session.open { load.await() } }
        opening.cancel()
        yield()
        session.close()
        assertEquals("the panel was disposed mid-load: no close to report", 0, session.closes.value)
        assertFalse(session.isOpen.value)
    }

    @Test fun outgoingTextAddsAboutLine() {
        val chip = EditorPanelChip("Slide 3")
        assertEquals("Make it bold\n\nAbout: Slide 3", EditorChatSend.outgoingText("Make it bold", chip))
        assertEquals("no chip, no line", "Make it bold", EditorChatSend.outgoingText("Make it bold", null))
        assertEquals(
            "text that already ends with the line is sent as it is",
            "Make it bold\n\nAbout: Slide 3",
            EditorChatSend.outgoingText("Make it bold\n\nAbout: Slide 3", chip),
        )
        // The wording comes from the string resource ("About: %1\$s" in English).
        assertEquals("Hola\n\nSobre: Slide 3", EditorChatSend.outgoingText("Hola", chip, aboutFormat = "Sobre: %1\$s"))
    }

    @Test fun strippingAboutLineForAnEditedMessage() {
        assertEquals("Make it bold", EditorChatSend.strippingAboutLine("Make it bold\n\nAbout: Title 1 · Slide 3"))
        assertEquals("Make it bold", EditorChatSend.strippingAboutLine("Make it bold"))
        assertEquals("Make it bold\n\nAbout the title", EditorChatSend.strippingAboutLine("Make it bold\n\nAbout the title"))
        assertEquals("One\n\nTwo\nAbout: x", EditorChatSend.strippingAboutLine("One\n\nTwo\nAbout: x"))
        assertEquals("Hola", EditorChatSend.strippingAboutLine("Hola\n\nSobre: x", aboutFormat = "Sobre: %1\$s"))
        // Edit and resend keeps exactly one line.
        val chip = EditorPanelChip("Slide 3")
        val sent = EditorChatSend.outgoingText("Make it bold", chip)
        assertEquals(sent, EditorChatSend.outgoingText(EditorChatSend.strippingAboutLine(sent), chip))
    }

    @Test fun attachmentOnlySendSavesJustTheAboutLine() {
        val chip = EditorPanelChip("Slide 3")
        assertEquals("no leading blank lines", "About: Slide 3", EditorChatSend.outgoingText("", chip))
        assertEquals("About: Slide 3", EditorChatSend.outgoingText("  \n ", chip))
        // Already just that line: sent as it is.
        assertEquals("About: Slide 3", EditorChatSend.outgoingText("About: Slide 3", chip))
        // Edited back into the composer: nothing left, and the resend saves the line once.
        assertEquals("", EditorChatSend.strippingAboutLine("About: Slide 3"))
        assertEquals("About: Slide 3", EditorChatSend.outgoingText(EditorChatSend.strippingAboutLine("About: Slide 3"), chip))
        assertEquals("Sobre: x", EditorChatSend.outgoingText("", EditorPanelChip("x"), aboutFormat = "Sobre: %1\$s"))
    }

    @Test fun keyboardOverlapIsMeasuredAgainstTheContainer() {
        // Window 844 tall, keyboard top at 544 (300 tall).
        assertEquals(300f, EditorChatKeyboard.overlap(keyboardTop = 544f, containerTop = 0f, containerBottom = 844f), 0.01f)
        // A container that stops 100 above the window bottom (a bottom toolbar): only what covers it.
        assertEquals(200f, EditorChatKeyboard.overlap(keyboardTop = 544f, containerTop = 0f, containerBottom = 744f), 0.01f)
        // Entirely above the keyboard, or no keyboard.
        assertEquals(0f, EditorChatKeyboard.overlap(keyboardTop = 544f, containerTop = 0f, containerBottom = 500f), 0.01f)
        assertEquals(0f, EditorChatKeyboard.overlap(keyboardTop = null, containerTop = 0f, containerBottom = 844f), 0.01f)
        // Never more than the container.
        assertEquals(100f, EditorChatKeyboard.overlap(keyboardTop = 0f, containerTop = 600f, containerBottom = 700f), 0.01f)
    }

    @Test fun earlierCountsMessagesBeforeTheLatestUserMessage() {
        fun m(role: String, queued: Boolean = false) = com.usesenko.app.ui.chat.ChatMessage(
            id = java.util.UUID.randomUUID().toString(), role = role, content = "x", isQueued = queued,
        )
        assertEquals(4, EditorChatEarlier.count(listOf(m("user"), m("assistant"), m("user"), m("assistant"), m("user"), m("assistant"))))
        assertEquals(0, EditorChatEarlier.count(emptyList()))
        assertEquals(0, EditorChatEarlier.count(listOf(m("assistant"))))
        assertEquals("a queued prompt isn't the latest message", 2, EditorChatEarlier.count(listOf(m("user"), m("assistant"), m("user"), m("user", queued = true))))
    }
}
