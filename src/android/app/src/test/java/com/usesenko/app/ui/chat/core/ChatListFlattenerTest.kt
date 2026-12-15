package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.FlatChatItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatListFlattenerTest {

    private fun m(id: String, role: String) = ChatMessage(id = id, role = role, content = "")

    @Test
    fun `resume continuation looks past system rows only`() {
        val msgs = listOf(m("u", "user"), m("a", "assistant"), m("s", "system"), m("s2", "system"), m("b", "assistant"))
        assertTrue(ChatListFlattener.continuesPreviousReply(msgs, 4))
        assertFalse(ChatListFlattener.continuesPreviousReply(msgs, 1))
        assertFalse(ChatListFlattener.continuesPreviousReply(listOf(m("s", "system"), m("a", "assistant")), 1))
        assertFalse(ChatListFlattener.continuesPreviousReply(msgs, 0))
    }

    @Test
    fun `live tail ends only at a later assistant row`() {
        val msgs = listOf(m("a", "assistant"), m("u", "user"), m("s", "system"), m("b", "assistant"))
        assertFalse(ChatListFlattener.isLiveTail(msgs, 0))
        assertFalse(ChatListFlattener.isLiveTail(msgs, 2))
        assertTrue(ChatListFlattener.isLiveTail(msgs, 3))
        assertTrue(ChatListFlattener.isLiveTail(listOf(m("a", "assistant"), m("u", "user"), m("s", "system")), 0))
    }

    @Test
    fun `copy markdown joins non-empty text blocks or falls back to content`() {
        val blocks = listOf(
            AssistantBlock("1", "text", "a"), AssistantBlock("2", "tool_use", "ignored"),
            AssistantBlock("3", "text", ""), AssistantBlock("4", "text", "b"),
        )
        assertEquals("a\n\nb", ChatListFlattener.copyMarkdown(ChatMessage("x", "assistant", "c", toolBlocks = blocks)))
        assertEquals("c", ChatListFlattener.copyMarkdown(ChatMessage("x", "assistant", "c")))
    }

    @Test
    fun `typing rule`() {
        val base = ChatMessage("x", "assistant", "", isStreaming = true)
        assertTrue(TypingIndicatorRule.shows(base))
        assertFalse(TypingIndicatorRule.shows(base.copy(isStreaming = false, isAwaitingModelResponse = true)))
        assertTrue(TypingIndicatorRule.shows(base.copy(content = "c", isAwaitingModelResponse = true)))
        val thinking = base.copy(toolBlocks = listOf(AssistantBlock("t", "thinking", "…")))
        assertTrue(TypingIndicatorRule.shows(thinking.copy(thinkingLevel = ThinkingLevel.OFF)))
        assertFalse(TypingIndicatorRule.shows(thinking.copy(thinkingLevel = ThinkingLevel.MAX)))
        assertFalse(TypingIndicatorRule.hasVisibleContent(base.copy(toolBlocks = listOf(AssistantBlock("i", "info", "note")))))
        assertTrue(TypingIndicatorRule.hasVisibleContent(base.copy(toolBlocks = listOf(AssistantBlock("w", "weird")))))
    }

    @Test
    fun `a text block that splits into nothing still renders as one row`() {
        // Whitespace-only content splits into no fragments; the block is kept whole.
        val msg = ChatMessage("x", "assistant", "", isStreaming = true, toolBlocks = listOf(AssistantBlock("b", "text", "\n\n")))
        val md = ChatListFlattener.build(listOf(msg)).filterIsInstance<FlatChatItem.AssistantMarkdownBlock>().single()
        assertEquals("\n\n", md.rawText)
        assertEquals(0, md.blockIndex)
        assertTrue(md.isLastBlockOfMessage)
        assertTrue(md.messageIsStreaming)
        val idle = ChatListFlattener.build(listOf(msg.copy(isStreaming = false)))
            .filterIsInstance<FlatChatItem.AssistantMarkdownBlock>().single()
        assertFalse(idle.isLastBlockOfMessage)
    }

    @Test
    fun `progress breadcrumbs do not change the rows`() {
        val msgs = List(250) { ChatMessage("m$it", if (it % 2 == 0) "user" else "assistant", "", toolBlocks = listOf(AssistantBlock("b$it", "text", "t"))) }
        assertEquals(
            ChatListFlattener.build(msgs).map { it.key },
            ChatListFlattener.build(msgs, sessionId = "s").map { it.key },
        )
    }

    @Test
    fun `every row kind can be renamed by the key ledger`() {
        val block = AssistantBlock("b", "thinking")
        val rows = listOf(
            FlatChatItem.AssistantText("m", block, false, "x"),
            FlatChatItem.AssistantThinking("m", block, true, false),
            FlatChatItem.AssistantToolUse("m", block.copy(kind = "tool_use"), emptyList()),
            FlatChatItem.AssistantInfo("m", block),
            FlatChatItem.AssistantTyping("m"),
            FlatChatItem.AssistantError("m", "e"),
            FlatChatItem.AssistantLegacyContent("m", "c", false),
            FlatChatItem.AssistantHeader("m"),
        )
        // Feed each row twice through a build-equivalent sink by duplicating
        // messages with the same id; checked via the public builder below.
        assertEquals(8, rows.map { it.contentType }.toSet().size)
        val dup = listOf(
            ChatMessage("m", "assistant", "legacy", isStreaming = true, error = "e", toolBlocks = listOf(block, AssistantBlock("i", "info", "n"))),
            ChatMessage("m", "user", "q"),
            ChatMessage("m", "assistant", "legacy", isStreaming = true, error = "e", toolBlocks = listOf(block, AssistantBlock("i", "info", "n"))),
        )
        val keys = ChatListFlattener.build(dup).map { it.key }
        assertEquals(keys.size, keys.toSet().size)
        assertTrue("thinking:m#2:b" in keys)
        assertTrue("info:m#2:i" in keys)
        assertTrue("error:m#2" in keys)
        assertTrue("legacy:m#2" in keys)
        assertTrue("header:m#2" in keys)
    }
}
