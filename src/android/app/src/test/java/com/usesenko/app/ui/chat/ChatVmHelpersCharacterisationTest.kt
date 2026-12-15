package com.usesenko.app.ui.chat

import com.usesenko.app.data.model.LLMError
import kotlinx.coroutines.CancellationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Characterisation of the small ChatViewModel helpers other chat files lean
 * on: JSON escaping for hand-built parts, partial tool-input parsing while a
 * tool call streams, tool-title fallbacks, stream-flush throttle tiers, the
 * long-session window, and the composer draft helpers. Recorded on the
 * pre-rewrite ChatViewModel.
 */
class ChatVmHelpersCharacterisationTest {

    private val vm = ChatVmHarness.windowVm(emptyList())

    // ── escapeJson ────────────────────────────────────────────────────────

    @Test
    fun `escapeJson quotes and escapes control characters`() {
        assertEquals("\"a\\\"b\\\\c\\nd\\re\\tf\"", vm.escapeJson("a\"b\\c\nd\re\tf"))
        assertEquals("\"\\u0001\\u001f\"", vm.escapeJson("\u0001\u001f"))
        assertEquals("\"é/✓\"", vm.escapeJson("é/✓"))
        assertEquals("\"\"", vm.escapeJson(""))
    }

    // ── extractPartialStringValue ─────────────────────────────────────────

    @Test
    fun `partial values read up to the closing quote or the end of the buffer`() {
        assertEquals("ls -la", vm.extractPartialStringValue("command", "{\"command\": \"ls -la\", \"x\": 1}"))
        assertEquals("ls -l", vm.extractPartialStringValue("command", "{\"command\":\"ls -l"))
        assertNull(vm.extractPartialStringValue("path", "{\"command\":\"ls\"}"))
        assertEquals("", vm.extractPartialStringValue("a", "{\"a\":\""))
    }

    @Test
    fun `partial values unescape common sequences and skip escaped quotes`() {
        assertEquals("say \"hi\"\nnext\tx/y\\z", vm.extractPartialStringValue("t", "{\"t\":\"say \\\"hi\\\"\\nnext\\tx\\/y\\\\z\"}"))
    }

    @Test
    fun `a trailing lone backslash is kept raw`() {
        assertEquals("abc\\", vm.extractPartialStringValue("t", "{\"t\":\"abc\\"))
    }

    @Test
    fun `the compact spelling is only tried after the spaced one`() {
        val json = "{\"k\":\"compact\", \"k\": \"spaced\"}"
        assertEquals("spaced", vm.extractPartialStringValue("k", json))
    }

    @Test
    fun `unescape order turns an escaped backslash-n into a newline`() {
        // `\\n` in JSON is a literal backslash followed by n; the naive
        // replace chain turns it into backslash + newline. Pinned as-is.
        assertEquals("\\\n", vm.extractPartialStringValue("t", "{\"t\":\"\\\\n\"}"))
    }

    // ── parseToolParams ───────────────────────────────────────────────────

    @Test
    fun `tool params parse to a map with json null as null`() {
        val m = vm.parseToolParams("{\"a\":1,\"b\":\"x\",\"c\":null}")
        assertEquals(1, m["a"])
        assertEquals("x", m["b"])
        assertTrue(m.containsKey("c"))
        assertNull(m["c"])
        assertTrue(vm.parseToolParams("   ").isEmpty())
        assertTrue(vm.parseToolParams("[1]").isEmpty())
        assertTrue(vm.parseToolParams("{bad").isEmpty())
    }

    // ── friendlyToolTitle (fallback branch) ───────────────────────────────

    @Test
    fun `unknown tool names are title-cased by underscore`() {
        assertEquals("Custom Tool Name", vm.friendlyToolTitle("custom_tool_name"))
        assertEquals("A B", vm.friendlyToolTitle("_a__b_"))
        assertEquals("Mcp", vm.friendlyToolTitle("mcp"))
        assertEquals("", vm.friendlyToolTitle(""))
    }

    // ── stream flush throttle ─────────────────────────────────────────────

    @Test
    fun `flush throttle grows with message length`() {
        assertEquals(200L, vm.streamFlushThrottleMs(0))
        assertEquals(200L, vm.streamFlushThrottleMs(499))
        assertEquals(300L, vm.streamFlushThrottleMs(500))
        assertEquals(300L, vm.streamFlushThrottleMs(1_999))
        assertEquals(500L, vm.streamFlushThrottleMs(2_000))
        assertEquals(500L, vm.streamFlushThrottleMs(31_999))
        assertEquals(1_000L, vm.streamFlushThrottleMs(32_000))
        assertEquals(1_500L, vm.streamFlushThrottleMs(64_000))
        assertEquals(2_000L, vm.streamFlushThrottleMs(128_000))
        assertEquals(50, ChatViewModel.NEWLINE_FLUSH_MIN_CHARS)
        assertEquals(5_000, ChatViewModel.NEWLINE_FLUSH_MAX_LEN)
    }

    @Test
    fun `flush state helpers drop exactly the requested ids`() {
        vm.streamFlushStates["a"] = ChatViewModel.StreamFlushState()
        vm.streamFlushStates["b"] = ChatViewModel.StreamFlushState()
        vm.streamFlushStates["c"] = ChatViewModel.StreamFlushState()
        vm.retainStreamFlushStates(setOf("a", "c"))
        assertEquals(setOf("a", "c"), vm.streamFlushStates.keys)
        vm.clearStreamFlushState("a")
        assertEquals(setOf("c"), vm.streamFlushStates.keys)
        vm.clearAllStreamFlushStates()
        assertTrue(vm.streamFlushStates.isEmpty())
    }

    // ── long-session window ───────────────────────────────────────────────

    private fun msgs(n: Int) = List(n) { ChatMessage(id = "m$it", role = if (it % 2 == 0) "user" else "assistant", content = "x") }

    @Test
    fun `load older is a no-op at or below the long-session threshold`() {
        val w = ChatVmHarness.windowVm(msgs(300))
        w.loadOlderMessages()
        assertEquals(200, ChatVmHarness.flow<Int>(w, "_visibleMessageCap").value)
    }

    @Test
    fun `load older grows the cap by a step and saturates at the total`() {
        val w = ChatVmHarness.windowVm(msgs(350))
        w.loadOlderMessages()
        assertEquals(300, ChatVmHarness.flow<Int>(w, "_visibleMessageCap").value)
        w.loadOlderMessages()
        assertEquals(350, ChatVmHarness.flow<Int>(w, "_visibleMessageCap").value)
        w.loadOlderMessages()
        assertEquals(350, ChatVmHarness.flow<Int>(w, "_visibleMessageCap").value)
    }

    @Test
    fun `window constants`() {
        assertEquals(200, ChatViewModel.INITIAL_VISIBLE_MESSAGE_CAP)
        assertEquals(100, ChatViewModel.VISIBLE_MESSAGE_CAP_STEP)
        assertEquals(300, ChatViewModel.LONG_SESSION_THRESHOLD)
    }

    // ── composer draft ────────────────────────────────────────────────────

    @Test
    fun `append to input joins the snippet and leaves blank snippets alone`() {
        vm.setInputText("draft\n")
        vm.appendToInputText("  more  ")
        assertEquals("draft\nmore ", ChatVmHarness.flow<String>(vm, "_inputText").value)
        vm.appendToInputText("   ")
        assertEquals("draft\nmore ", ChatVmHarness.flow<String>(vm, "_inputText").value)
    }

    @Test
    fun `attached-files xml strip keeps surrounding text`() {
        assertEquals("ab", vm.stripAttachedFilesXml("a<user-attached-files>x</user-attached-files>b"))
        assertEquals("a", vm.stripAttachedFilesXml("a<user-attached-files>never closed"))
        assertEquals("plain", vm.stripAttachedFilesXml("plain"))
    }

    // ── companion policies ────────────────────────────────────────────────

    @Test
    fun `split-on-error excludes size-independent failures`() {
        assertFalse(ChatViewModel.shouldSplitOnError(CancellationException("x")))
        assertFalse(ChatViewModel.shouldSplitOnError(java.io.IOException("x")))
        assertTrue(ChatViewModel.shouldSplitOnError(IllegalStateException("x")))
        assertTrue(ChatViewModel.shouldSplitOnError(LLMError.ProviderError("too long")))
    }

    @Test
    fun `turn and token ceilings`() {
        assertEquals(200, ChatViewModel.MAX_AGENT_TURNS)
        assertEquals(1024, ChatViewModel.MIN_MAX_TOKENS)
        assertEquals(128_000, ChatViewModel.GLOBAL_MAX_TOKENS_CEILING)
        assertEquals(3, ChatViewModel.COMPACT_KEEP_RECENT_USER_TURNS)
        assertEquals(10, ChatViewModel.TOOL_INPUT_CHUNK_RING_MAX)
        assertEquals(listOf(1, 2, 4), ChatViewModel.AUTO_RETRY_DELAYS_SEC.toList())
        assertEquals(
            setOf(ToolBlockStatus.STREAMING, ToolBlockStatus.PENDING, ToolBlockStatus.RUNNING),
            ChatViewModel.IN_FLIGHT_TOOL_STATUSES,
        )
        assertEquals(
            "<system-reminder>The user cancelled this operation. The returned result may be incomplete.</system-reminder>",
            ChatViewModel.CANCELLED_MARKER,
        )
    }
}
