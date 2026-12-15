package com.usesenko.app.ui.chat

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import com.usesenko.app.data.model.ThinkingLevel
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.DelicateCoroutinesApi
import kotlinx.coroutines.GlobalScope
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.launch
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/** The ViewModel shell's own rules, on a VM allocated without its constructor. */
class ChatViewModelShellTest {

    private fun inParallel(threads: Int, work: (Int) -> Unit) {
        val start = CountDownLatch(1)
        val pool = Executors.newFixedThreadPool(threads)
        repeat(threads) { n ->
            pool.execute {
                start.await()
                work(n)
            }
        }
        start.countDown()
        pool.shutdown()
        assertTrue(pool.awaitTermination(20, TimeUnit.SECONDS))
    }

    @Test
    fun `read-only twins are the mutable flows, even without a constructor`() {
        val vm = ChatVmHarness.windowVm(emptyList())
        assertSame(ChatVmHarness.flow<List<ChatMessage>>(vm, "_messages"), vm.messages)
        assertSame(ChatVmHarness.flow<Int>(vm, "_visibleMessageCap"), vm.visibleMessageCap)
        assertSame(ChatVmHarness.flow<String>(vm, "_inputText"), vm.inputText)
        assertSame(ChatVmHarness.flow<Int?>(vm, "_pendingCaret"), vm.pendingCaret)
    }

    @Test
    fun `snippets arriving together are all kept`() {
        val vm = ChatVmHarness.windowVm(emptyList())
        inParallel(8) { thread -> repeat(200) { vm.appendToInputText("t$thread-$it") } }
        val lines = vm.inputText.value.split(Regex("\\s+")).filter { it.isNotEmpty() }
        assertEquals(8 * 200, lines.toSet().size)
    }

    @Test
    fun `a pending caret is handed to one reader only`() {
        val vm = ChatVmHarness.windowVm(emptyList())
        repeat(200) {
            ChatVmHarness.flow<Int?>(vm, "_pendingCaret").value = 3
            val takers = AtomicInteger()
            inParallel(4) { if (vm.consumePendingCaret() != null) takers.incrementAndGet() }
            assertEquals(1, takers.get())
        }
        assertNull(vm.consumePendingCaret())
    }

    @OptIn(DelicateCoroutinesApi::class)
    private fun sleepingJob() = GlobalScope.launch(start = CoroutineStart.LAZY) { awaitCancellation() }

    @Test
    fun `ending one stream cancels its trailing flush only`() {
        val vm = ChatVmHarness.windowVm(emptyList())
        val ended = sleepingJob()
        val live = sleepingJob()
        vm.streamFlushStates["ended"] = ChatViewModel.StreamFlushState().also { it.trailingJob = ended }
        vm.streamFlushStates["live"] = ChatViewModel.StreamFlushState().also { it.trailingJob = live }
        vm.clearStreamFlushState("ended")
        assertTrue(ended.isCancelled)
        assertTrue(!live.isCancelled)
        assertEquals(setOf("live"), vm.streamFlushStates.keys)
        vm.clearAllStreamFlushStates()
        assertTrue(live.isCancelled)
        assertTrue(vm.streamFlushStates.isEmpty())
    }

    @Test
    fun `flush state starts empty`() {
        val state = ChatViewModel.StreamFlushState()
        assertEquals(0L, state.lastFlushMs)
        assertEquals(0, state.lastFlushedLen)
        assertNull(state.trailingJob)
        assertNull(state.pendingContent)
        assertEquals(emptyList<AssistantBlock>(), state.pendingBlocks)
        assertEquals(false, state.pendingAwaiting)
    }

    @Test
    fun `a command without its own subtitle passes through the menu unchanged`() {
        val vm = ChatVmHarness.composerVm()
        val other = SlashCommand(id = "other", icon = Icons.Default.Delete, title = "Other", subtitle = "as is")
        ChatVmHarness.set(vm, "availableSlashCommands", listOf(other))
        ChatVmHarness.set(vm, "_memoryEnabled", kotlinx.coroutines.flow.MutableStateFlow(true))
        ChatVmHarness.set(vm, "_thinkingLevel", kotlinx.coroutines.flow.MutableStateFlow(ThinkingLevel.OFF))
        assertEquals(listOf(other), vm.filteredSlashCommands())
        ChatVmHarness.flow<String>(vm, "_slashFilter").value = "nothing matches this"
        assertEquals(emptyList<SlashCommand>(), vm.filteredSlashCommands())
    }

    @Test
    fun `compaction progress keeps its defaults`() {
        val progress = ChatViewModel.CompactProgress(startedAtMs = 5L)
        assertEquals(0, progress.depth)
        assertEquals(0, progress.callsIssued)
        assertEquals(ChatViewModel.MAX_COMPACT_LLM_CALLS, progress.callBudget)
        assertEquals(0, progress.timeoutSeconds)
    }

    @Test
    fun `in-flight statuses are the three without a committed result`() {
        assertEquals(
            setOf(ToolBlockStatus.STREAMING, ToolBlockStatus.PENDING, ToolBlockStatus.RUNNING),
            ChatViewModel.IN_FLIGHT_TOOL_STATUSES,
        )
    }
}

/** Saved rows and positional callers depend on these shapes. */
class ChatModelsContractTest {

    private val promptQueue = File("src/main/java/com/usesenko/app/ui/chat/ChatPromptQueue.kt")

    @Test
    fun `the wording the prompt queue writes is recognised byte for byte`() {
        val wording = Regex("""content = "(\(Interrupted mid-task[^"]*)"""")
            .find(promptQueue.readText())?.groupValues?.get(1)
        assertTrue("wording not found in ${promptQueue.absolutePath}", wording != null)
        assertTrue(ChatMessage.isInternalBridgeText(wording!!))
        assertTrue(!ChatMessage.isInternalBridgeText(wording.dropLast(1)))
    }

    @Test
    fun `tool statuses keep their order`() {
        assertEquals(
            listOf("STREAMING", "PENDING", "RUNNING", "SUCCESS", "FAILED", "CANCELLED", "TIMEOUT"),
            ToolBlockStatus.entries.map { it.name },
        )
    }

    @Test
    fun `an assistant block is text only for the text kind`() {
        assertTrue(AssistantBlock(id = "a", kind = "text").isText)
        for (kind in listOf("tool_use", "thinking", "info")) assertTrue(!AssistantBlock(id = "a", kind = kind).isText)
    }

    @Test
    fun `message defaults stay empty and field order stays positional`() {
        val message = ChatMessage("id", "user", "hi", true, true)
        assertEquals(listOf("id", "user", "hi"), listOf(message.id, message.role, message.content))
        assertTrue(message.isStreaming && message.isAwaitingModelResponse)
        val plain = ChatMessage("id", "user", "hi")
        assertEquals(false, plain.isQueued)
        assertEquals(false, plain.isCompactedHistory)
        assertEquals(emptyList<String>(), plain.sourceDbIds)
    }
}
