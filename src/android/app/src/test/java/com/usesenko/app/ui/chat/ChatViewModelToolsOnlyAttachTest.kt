package com.usesenko.app.ui.chat

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.tools.AgentTools
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorDocumentCatalog
import com.usesenko.app.ui.editor.host.EditorContextNote
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.editor.panel.EditorChatSession
import java.util.UUID
import java.util.concurrent.Executors
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The lighter attach a chat-opened browser uses (iOS twin: ToolsOnlyAttachTests): the host's tools, prompt section
 * and note join the owning chat's requests, but the chat stays a normal chat (not embedded, no documentRef, tracked
 * like any run) and a detach leaves its reply going.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class ChatViewModelToolsOnlyAttachTest {
    private val mainExecutor = Executors.newSingleThreadExecutor { Thread(it, "test-main") }
    private val mainDispatcher = mainExecutor.asCoroutineDispatcher()
    private val browserRef = DocumentRef("browser", "home", "Browser")
    private val note = "Tab 2 of 3"

    @Before fun setUp() = Dispatchers.setMain(mainDispatcher)

    @After fun tearDown() {
        Dispatchers.resetMain()
        mainDispatcher.close()
    }

    private fun host() = FakeEditorHost(
        documentRef = browserRef,
        promptSection = "You are in the user's browser with the senko_test tool.",
        note = note,
    )

    private fun vm(sid: String = "tools-${UUID.randomUUID()}"): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "agentHistory", mutableListOf(LLMMessage(LLMMessage.Role.USER, "open the second tab")))
        ChatVmHarness.set(vm, "_compactSummary", MutableStateFlow<String?>(null))
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(false))
        ChatVmHarness.set(vm, "sessionId", sid)
        ChatVmHarness.set(vm, "realSessionId", sid)
        ChatVmHarness.set(vm, "_messages", MutableStateFlow(listOf(ChatMessage("m1", "assistant", "Working on it"))))
        ChatVmHarness.set(vm, "streamFlushStates", HashMap<String, ChatViewModel.StreamFlushState>())
        ChatVmHarness.set(vm, "_streamingById", MutableStateFlow(emptyMap<String, Any>()))
        return vm
    }

    private fun texts(m: LLMMessage): List<String> =
        m.contentParts.filterIsInstance<AgentContentPart.Text>().map { it.text }.ifEmpty { listOf(m.content) }

    @Test fun toolsOnlyAddsToolsPromptAndNote() {
        val vm = vm()
        val host = host()
        vm.attach(host, EditorAttachMode.TOOLS_ONLY)
        assertFalse(vm.isEmbedded)
        assertNull(vm.documentRef)
        assertEquals(EditorAttachMode.TOOLS_ONLY, vm.editorAttachMode)

        assertTrue("senko_test" in vm.withEditorTools(AgentTools.makeAgentTools()).map { it.name })
        assertEquals(host.promptSection, vm.editorPromptFragment())
        val history = runBlocking(Dispatchers.IO) { vm.requestHistory() }
        assertTrue(texts(history.last { it.role == LLMMessage.Role.USER }).any { it.contains(EditorContextNote.OPEN) && it.contains(note) })

        val run = EditorRunState()
        val result = runBlocking(Dispatchers.IO + run) { vm.executeTool("senko_test", "{\"x\":1}", "t1", mutableListOf(), "a1", "") }
        assertEquals("host did senko_test", result.output)
        runBlocking(Dispatchers.IO) { vm.finishEditorMessage(run, EditorMessageOutcome.COMPLETED) }
        assertEquals(listOf(EditorMessageOutcome.COMPLETED), host.ends)

        // A normal chat's run: foreground service, overlay and notifications as usual.
        vm.markRunActive {}
        assertTrue(vm.activeSessionId in SessionActivityTracker.activeSessions.value)
        vm.markRunInactive()
        assertFalse(vm.activeSessionId in SessionActivityTracker.activeSessions.value)
        assertFalse(vm.isEmbedded)
        assertNull(vm.documentRef)
    }

    /** A Code conversation never takes a tools-only host: attach itself refuses it, whoever calls it. */
    @Test fun codeConversationRefusesAToolsOnlyAttach() {
        val vm = vm()
        val code = DocumentRef("code", "p1", "Project")
        vm.documentRef = code
        vm.attach(host(), EditorAttachMode.TOOLS_ONLY)
        assertNull("no lent host", vm.editorHost)
        assertEquals(code, vm.documentRef)
        assertNull(vm.editorPromptFragment()?.takeIf { it.contains("senko_test") })
        assertFalse("senko_test" in vm.withEditorTools(AgentTools.makeAgentTools()).map { it.name })
        // An ordinary chat still takes it (control).
        val plain = vm()
        plain.attach(host(), EditorAttachMode.TOOLS_ONLY)
        assertEquals(EditorAttachMode.TOOLS_ONLY, plain.editorAttachMode)
    }

    /**
     * Containment ruling: a chat's link gate fails closed while its kind is unknown. Unknown → gated, known ordinary →
     * main's handling, Code → gated; a draft (no row, no document) is ordinary at once.
     */
    @Test fun linkGateFailsClosedWhileTheKindIsUnknown() {
        val vm = vm()
        val sid = vm.activeSessionId
        assertNull(com.usesenko.app.sandbox.ExecutionCoordinator.knownOwnsShell(sid))
        assertTrue("unknown kind: gated", vm.linksGated)
        com.usesenko.app.sandbox.ExecutionCoordinator.noteOrdinary(sid)
        assertEquals(false, com.usesenko.app.sandbox.ExecutionCoordinator.knownOwnsShell(sid))
        assertFalse("known ordinary: main's handling", vm.linksGated)
        com.usesenko.app.sandbox.ShellScopeRegistry.markOwned(sid)
        assertTrue("known Code: gated", vm.linksGated)

        val draft = vm("__new__${UUID.randomUUID()}")
        ChatVmHarness.set(draft, "realSessionId", "")
        assertFalse("a draft is an ordinary chat at once", draft.linksGated)
    }

    @Test fun toolsOnlyDetachKeepsStreaming() {
        val vm = vm()
        val host = host()
        vm.attach(host, EditorAttachMode.TOOLS_ONLY)
        vm._isStreaming.value = true
        vm.detach()
        assertNull(vm.editorHost)
        assertNull(vm.editorAttachMode)
        assertTrue("a tools-only detach doesn't stop the reply", vm._isStreaming.value)
        assertEquals(emptyList<EditorMessageOutcome>(), host.ends)
        assertNull(vm.documentRef)
    }

    /**
     * Greptile r1 (P2): tools-only attach, the run starts, the panel closes mid-run. A later senko_test call in the same
     * run gets the kind's closed text (not "Unknown tool"), the tool stays offered and no documentRef is set. Once the
     * run ends, the next run has no senko_test.
     */
    @Test fun detachMidRunAnswersClosedThenNextRunHasNoTool() {
        val closed = "The Browser is closed (test)."
        val host = host()
        EditorDocumentCatalog.register("browser", host.tools, closed) { _, _ -> false }
        try {
            val vm = vm()
            vm.attach(host, EditorAttachMode.TOOLS_ONLY)
            val run = EditorRunState()
            vm.beginEditorRun(run)
            vm._isStreaming.value = true
            val first = runBlocking(Dispatchers.IO + run) { vm.executeTool("senko_test", "{\"x\":1}", "t1", mutableListOf(), "a1", "") }
            assertEquals("host did senko_test", first.output)

            vm.detach()
            assertTrue("still offered for the rest of the run", "senko_test" in vm.withEditorTools(AgentTools.makeAgentTools(), run).map { it.name })
            val later = runBlocking(Dispatchers.IO + run) { vm.executeTool("senko_test", "{\"x\":2}", "t2", mutableListOf(), "a1", "") }
            assertEquals(closed, later.output)
            assertFalse(later.success)
            assertEquals("only the call before the detach reached the host", 1, host.calls.size)
            assertNull("no document link", vm.documentRef)

            vm.endEditorRun(run)
            vm._isStreaming.value = false
            val next = EditorRunState()
            vm.beginEditorRun(next)
            assertFalse("the next run has no senko_test", "senko_test" in vm.withEditorTools(AgentTools.makeAgentTools(), next).map { it.name })
            val stray = runBlocking(Dispatchers.IO + next) { vm.executeTool("senko_test", "{}", "t3", mutableListOf(), "a2", "") }
            assertEquals("Unknown tool: senko_test", stray.output)
            vm.endEditorRun(next)
            assertNull(vm.documentRef)
        } finally {
            EditorDocumentCatalog.reset()
        }
    }

    /**
     * Coordinator follow-up: the detached tools belong to the run that was live at the detach. Run A is still ending
     * (not yet out of the live runs) when run B's first request is built: B's request has no senko_test and a call in B
     * is an unknown tool, while A still answers closed.
     */
    @Test fun endingRunsDetachedToolsDontLeakIntoTheNextRun() {
        val closed = "The Browser is closed (test)."
        val host = host()
        EditorDocumentCatalog.register("browser", host.tools, closed) { _, _ -> false }
        try {
            val vm = vm()
            vm.attach(host, EditorAttachMode.TOOLS_ONLY)
            val a = EditorRunState()
            vm.beginEditorRun(a)
            vm.detach()
            assertTrue("A keeps the tool", "senko_test" in vm.withEditorTools(AgentTools.makeAgentTools(), a).map { it.name })

            val b = EditorRunState()
            vm.beginEditorRun(b)
            assertFalse("B's first request has no senko_test", "senko_test" in vm.withEditorTools(AgentTools.makeAgentTools(), b).map { it.name })
            val inB = runBlocking(Dispatchers.IO + b) { vm.executeTool("senko_test", "{}", "t1", mutableListOf(), "a2", "") }
            assertEquals("Unknown tool: senko_test", inB.output)
            val inA = runBlocking(Dispatchers.IO + a) { vm.executeTool("senko_test", "{}", "t2", mutableListOf(), "a1", "") }
            assertEquals(closed, inA.output)
            vm.endEditorRun(a)
            vm.endEditorRun(b)
        } finally {
            EditorDocumentCatalog.reset()
        }
    }

    /** A detach with no run live leaves nothing behind. */
    @Test fun detachWithoutRunLeavesNoTools() {
        val vm = vm()
        vm.attach(host(), EditorAttachMode.TOOLS_ONLY)
        vm.detach()
        assertTrue(vm.editorTools().isEmpty())
    }

    /** The weak host may already be collected: the stored mode still decides. */
    @Test fun toolsOnlyDetachAfterHostIsGoneKeepsStreaming() {
        val vm = vm()
        vm.attach(host(), EditorAttachMode.TOOLS_ONLY)
        vm.editorHostRef = java.lang.ref.WeakReference(null)
        vm._isStreaming.value = true
        vm.detach()
        assertTrue(vm._isStreaming.value)
    }

    @Test fun embeddedDetachStillCancels() {
        val vm = vm()
        val host = host()
        vm.attach(host)
        assertTrue(vm.isEmbedded)
        assertEquals(EditorAttachMode.EMBEDDED, vm.editorAttachMode)
        assertEquals(browserRef, vm.documentRef)
        // No reply bubble yet, so the Stop's cleanup has nothing to fold.
        vm._messages.value = emptyList()
        vm._isStreaming.value = true
        vm.detach()
        assertFalse("an embedded detach stops the reply", vm._isStreaming.value)
        assertNull(vm.editorHost)
        assertFalse(vm.isEmbedded)
        assertEquals("the chat still belongs to the document", browserRef, vm.documentRef)
    }

    @Test fun reattachEmbeddedAfterToolsOnly() {
        val vm = vm()
        vm.attach(host(), EditorAttachMode.TOOLS_ONLY)
        vm.attach(host())
        assertTrue(vm.isEmbedded)
        assertEquals(EditorAttachMode.EMBEDDED, vm.editorAttachMode)
    }

    @Test fun toolsOnlySessionCloseDetachesWithoutStopping() {
        val vm = vm()
        val host = host()
        val session = EditorChatSession(browserRef, host, EditorAttachMode.TOOLS_ONLY)
        assertEquals(EditorAttachMode.TOOLS_ONLY, session.mode)
        session.open(vm)
        assertSame(host, vm.editorHost)
        assertFalse(vm.isEmbedded)
        vm._isStreaming.value = true
        session.close()
        assertNull(vm.editorHost)
        assertTrue(vm._isStreaming.value)
        assertEquals(1, session.closes.value)
    }

    /** Removing a session from the store ends any editor's hold on its view model. */
    @Test fun releasingTheSessionDetachesItsHost() {
        val sid = "release-${UUID.randomUUID()}"
        val vm = vm(sid)
        val factory = object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T = vm as T
        }
        assertSame(vm, ViewModelProvider(ChatViewModelStore.ownerFor(sid), factory)[ChatViewModel::class.java])
        vm.attach(host(), EditorAttachMode.TOOLS_ONLY)
        ChatViewModelStore.release(sid)
        assertNull(vm.editorHost)
    }
}
