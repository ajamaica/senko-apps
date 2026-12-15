package com.usesenko.app.ui.chat.screen

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelOverrides
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.ChatVmHarness
import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.SelectionController
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.TextPosition
import com.usesenko.app.ui.chat.TextShard
import com.usesenko.app.ui.chat.TextShardId
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.core.ChatListFlattener
import com.usesenko.app.ui.chat.core.CompactionBudget
import com.usesenko.app.ui.chat.dismissMentionMenu
import com.usesenko.app.ui.chat.messages.ToolStatusLook
import com.usesenko.app.ui.chat.text.GridLayout
import com.usesenko.app.ui.chat.updateMentionMenuState
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Pins the logic inside the regions of the chat screens that are rewritten from
 * docs/cleanroom/android/chat-screens-holes.md. Each test names the hole it covers.
 * Written against the code before the regions were removed; it must pass unchanged
 * after the fill.
 */
class ChatScreensHolesTest {

    // ── ChatListFlattener.overlay (core/ChatListFlattener.kt) ──────────────────

    private fun msg(id: String, role: String = "assistant", content: String = "old") =
        ChatMessage(id = id, role = role, content = content)

    @Test
    fun `overlay without live deltas returns the very same list`() {
        val list = listOf(msg("a"), msg("b"))
        assertSame(list, ChatListFlattener.overlay(list, emptyMap()))
    }

    @Test
    fun `overlay copies the delta into its message and marks it streaming`() {
        val untouched = msg("u", role = "user", content = "question")
        val live = msg("a").copy(error = "kept", thinkingLevel = ThinkingLevel.HIGH)
        val block = AssistantBlock(id = "t1", kind = "tool_use", toolName = "shell")
        val delta = StreamingDelta(content = "new text", toolBlocks = listOf(block), isAwaitingModelResponse = true)
        val out = ChatListFlattener.overlay(listOf(untouched, live), mapOf("a" to delta, "missing" to delta))
        assertEquals(2, out.size)
        assertSame(untouched, out[0])
        val merged = out[1]
        assertEquals("a", merged.id)
        assertEquals("new text", merged.content)
        assertTrue(merged.isStreaming)
        assertTrue(merged.isAwaitingModelResponse)
        assertEquals(listOf(block), merged.toolBlocks)
        assertEquals("kept", merged.error)
        assertEquals(ThinkingLevel.HIGH, merged.thinkingLevel)
    }

    @Test
    fun `overlay copies a false awaiting flag too`() {
        val live = msg("a").copy(isAwaitingModelResponse = true)
        val delta = StreamingDelta(content = "", toolBlocks = emptyList(), isAwaitingModelResponse = false)
        val merged = ChatListFlattener.overlay(listOf(live), mapOf("a" to delta)).single()
        assertFalse(merged.isAwaitingModelResponse)
        assertEquals("", merged.content)
        assertTrue(merged.isStreaming)
    }

    // ── ChatViewModel.dismissMentionMenu (ChatViewModelMentionExt.kt) ─────────

    @Test
    fun `dismissing an open mention picker resets its four fields`() {
        val vm = ChatVmHarness.composerVm()
        vm.updateMentionMenuState("see @rea", 8)
        assertTrue(ChatVmHarness.flow<Boolean>(vm, "_showMentionMenu").value)
        vm.dismissMentionMenu()
        assertFalse(ChatVmHarness.flow<Boolean>(vm, "_showMentionMenu").value)
        assertEquals("", ChatVmHarness.flow<String>(vm, "_mentionFilter").value)
        assertEquals(-1, ChatVmHarness.flow<Int>(vm, "_mentionAnchor").value)
        assertEquals(-1, ChatVmHarness.flow<Int>(vm, "_mentionSelectedIndex").value)
    }

    // ── SelectionController.hitTestStrict (SenkoTextKitSelection.kt) ──────────

    @Test
    fun `strict hit test skips a detached shard and misses outside every shard`() {
        val c = SelectionController()
        val detached = TextShardId("m", "mdblock:m:0")
        val placed = TextShardId("m", "mdblock:m:1")
        c.register(TextShard(detached, "hello", GridLayout("hello"), { Offset.Zero }, { IntSize(500, 500) }))
        c.register(TextShard(placed, "world", GridLayout("world"), { Offset(100f, 100f) }, { IntSize(50, 20) }))
        assertNull(c.hitTestStrict(Offset(10f, 10f)))
        assertEquals(TextPosition(placed, 2), c.hitTestStrict(Offset(122f, 110f)))
        assertNull(c.hitTestStrict(Offset(122f, 130f)))
    }

    // ── ChatViewModel.currentModelMaxThinkingLevel (ChatViewModel.kt) ─────────

    private fun thinkingVm(config: ProviderConfig, activeEntryId: String?, model: LLMModel?): ChatViewModel {
        val repo = ChatVmHarness.allocate(ProviderRepository::class.java)
        ChatVmHarness.set(repo, "config", MutableStateFlow(config))
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "providerRepository", repo)
        ChatVmHarness.set(vm, "_activeEntryId", MutableStateFlow(activeEntryId))
        ChatVmHarness.set(vm, "currentModel", model)
        return vm
    }

    private val reasoning = LLMModel(id = "plain-model", displayName = "Plain", provider = "p", supportsReasoning = true)
    private val noReasoning = LLMModel(id = "plain-model", displayName = "Plain", provider = "p", supportsReasoning = false)

    @Test
    fun `thinking ceiling prefers the pinned entry's override`() {
        val entry = ModelEntry(providerInstanceId = "i", baseModel = reasoning, overrides = ModelOverrides(maxThinkingLevel = ThinkingLevel.LOW), uuid = "e1")
        val vm = thinkingVm(ProviderConfig(modelEntries = mutableListOf(entry)), "e1", noReasoning)
        assertEquals(ThinkingLevel.LOW, vm.currentModelMaxThinkingLevel)
    }

    @Test
    fun `thinking ceiling falls back to the bound model when the entry is unknown or unset`() {
        val vmUnknown = thinkingVm(ProviderConfig(), "gone", noReasoning)
        assertEquals(ThinkingLevel.OFF, vmUnknown.currentModelMaxThinkingLevel)
        val vmUnset = thinkingVm(ProviderConfig(), null, noReasoning)
        assertEquals(ThinkingLevel.OFF, vmUnset.currentModelMaxThinkingLevel)
    }

    @Test
    fun `thinking ceiling with neither entry nor model is xhigh`() {
        assertEquals(ThinkingLevel.XHIGH, thinkingVm(ProviderConfig(), null, null).currentModelMaxThinkingLevel)
    }

    // ── CompactionBudget.shouldSplitOnError (core/CompactionBudget.kt) ────────

    @Test
    fun `summary failures that are not about size never split`() {
        assertFalse(CompactionBudget.shouldSplitOnError(CancellationException("x")))
        assertFalse(CompactionBudget.shouldSplitOnError(LLMError.Cancelled()))
        assertFalse(CompactionBudget.shouldSplitOnError(LLMError.NetworkError(RuntimeException("n"))))
        assertFalse(CompactionBudget.shouldSplitOnError(LLMError.RateLimited()))
        assertFalse(CompactionBudget.shouldSplitOnError(LLMError.TransientError("503")))
        assertFalse(CompactionBudget.shouldSplitOnError(LLMError.InvalidApiKey()))
        assertFalse(CompactionBudget.shouldSplitOnError(java.io.IOException("io")))
        assertFalse(CompactionBudget.shouldSplitOnError(java.net.SocketTimeoutException("t")))
    }

    @Test
    fun `other summary failures split`() {
        assertTrue(CompactionBudget.shouldSplitOnError(LLMError.ProviderError("too long")))
        assertTrue(CompactionBudget.shouldSplitOnError(LLMError.DecodingError(RuntimeException("d"))))
        assertTrue(CompactionBudget.shouldSplitOnError(LLMError.Unknown(null)))
        assertTrue(CompactionBudget.shouldSplitOnError(IllegalStateException("x")))
    }

    // ── ToolStatusLook.clipboardWord (messages/ToolStatusLook.kt) ─────────────

    @Test
    fun `clipboard status words`() {
        assertEquals("unknown", ToolStatusLook.clipboardWord(null))
        assertEquals("success", ToolStatusLook.clipboardWord(ToolBlockStatus.SUCCESS))
        assertEquals("error", ToolStatusLook.clipboardWord(ToolBlockStatus.FAILED))
        assertEquals("timeout", ToolStatusLook.clipboardWord(ToolBlockStatus.TIMEOUT))
        assertEquals("cancelled", ToolStatusLook.clipboardWord(ToolBlockStatus.CANCELLED))
        assertEquals("running", ToolStatusLook.clipboardWord(ToolBlockStatus.RUNNING))
        assertEquals("running", ToolStatusLook.clipboardWord(ToolBlockStatus.PENDING))
        assertEquals("running", ToolStatusLook.clipboardWord(ToolBlockStatus.STREAMING))
    }

    // ── ChatRows.hangDiagLength (screen/ListRules.kt) ─────────────────────────

    @Test
    fun `hang diagnostics length per row kind`() {
        val user = FlatChatItem.UserBubble(msg("u", role = "user", content = "12345"))
        assertEquals(5, ChatRows.hangDiagLength(user))
        val block = AssistantBlock(id = "b", kind = "text", content = "xy")
        val text = FlatChatItem.AssistantText(messageId = "a", block = block, isStreaming = false, messageMarkdown = "abcdefg")
        assertEquals(7, ChatRows.hangDiagLength(text))
        val tool = FlatChatItem.AssistantToolUse(messageId = "a", block = block, allToolBlocks = listOf(block))
        assertEquals(0, ChatRows.hangDiagLength(tool))
    }
}
