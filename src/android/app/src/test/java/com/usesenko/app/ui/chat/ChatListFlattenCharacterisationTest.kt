package com.usesenko.app.ui.chat

import com.usesenko.app.data.model.ThinkingLevel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Characterisation of the chat list flattening (messages → LazyColumn rows)
 * recorded on the pre-rewrite ChatFlatItems.kt. Row KEYS are the LazyColumn
 * identity (scroll anchoring, the up-button walk, test tags), so every key is
 * pinned literally.
 */
class ChatListFlattenCharacterisationTest {

    private fun user(id: String, text: String = "q") = ChatMessage(id = id, role = "user", content = text)
    private fun sys(id: String) = ChatMessage(id = id, role = "system", content = "", toolBlocks = listOf(info("i_$id")))
    private fun assistant(
        id: String,
        vararg blocks: AssistantBlock,
        content: String = "",
        streaming: Boolean = false,
        awaiting: Boolean = false,
        level: ThinkingLevel? = null,
        error: String? = null,
    ) = ChatMessage(
        id = id, role = "assistant", content = content, isStreaming = streaming,
        isAwaitingModelResponse = awaiting, toolBlocks = blocks.toList(), thinkingLevel = level, error = error,
    )
    private fun textBlock(id: String, content: String) = AssistantBlock(id = id, kind = "text", content = content)
    private fun thinking(id: String) = AssistantBlock(id = id, kind = "thinking", content = "…")
    private fun tool(id: String, status: ToolBlockStatus = ToolBlockStatus.SUCCESS) =
        AssistantBlock(id = id, kind = "tool_use", toolStatus = status)
    private fun info(id: String) = AssistantBlock(id = id, kind = "info", content = "note")

    private fun keys(messages: List<ChatMessage>) = buildFlatChatItems(messages).map { it.key }

    @Test
    fun `a simple exchange flattens to user, header and markdown rows`() {
        val rows = buildFlatChatItems(listOf(user("u1"), assistant("a1", textBlock("b1", "hello"))))
        assertEquals(listOf("user:u1", "header:a1", "mdblock:a1:b1:0"), rows.map { it.key })
        assertEquals(listOf("user", "header", "mdblock"), rows.map { it.contentType })
    }

    @Test
    fun `every block kind has its own key prefix`() {
        val msg = assistant(
            "a1", thinking("th"), tool("t1"), info("in"), textBlock("tx", "x"),
            streaming = true, awaiting = true, error = "bad",
        )
        assertEquals(
            listOf("header:a1", "thinking:a1:th", "tool:a1:t1", "info:a1:in", "mdblock:a1:tx:0", "typing:a1", "error:a1"),
            keys(listOf(msg)),
        )
    }

    @Test
    fun `unknown block kinds render as tool rows`() {
        val msg = assistant("a1", AssistantBlock(id = "w", kind = "weird"))
        assertEquals(listOf("header:a1", "tool:a1:w"), keys(listOf(msg)))
    }

    @Test
    fun `back-to-back user bubbles are flagged`() {
        val rows = buildFlatChatItems(listOf(user("u1"), user("u2"), assistant("a1", textBlock("b", "x")), user("u3")))
        val bubbles = rows.filterIsInstance<FlatChatItem.UserBubble>()
        assertEquals(listOf(false, true, false), bubbles.map { it.precededByUser })
    }

    @Test
    fun `a resumed assistant turn has no second header, even across system rows`() {
        val k = keys(listOf(user("u1"), assistant("a1", textBlock("b", "x")), sys("s1"), assistant("a2", textBlock("c", "y"))))
        assertEquals(listOf("user:u1", "header:a1", "mdblock:a1:b:0", "info:s1:i_s1", "mdblock:a2:c:0"), k)
    }

    @Test
    fun `system messages never get a header`() {
        assertEquals(listOf("info:s1:i_s1"), keys(listOf(sys("s1"))))
    }

    @Test
    fun `the live last turn keeps one row per paragraph`() {
        val body = "p1\n\np2\n\np3"
        val k = keys(listOf(user("u1"), assistant("a1", textBlock("b", body))))
        assertEquals(listOf("user:u1", "header:a1", "mdblock:a1:b:0", "mdblock:a1:b:1", "mdblock:a1:b:2"), k)
    }

    @Test
    fun `an older turn coalesces its paragraphs once a later assistant turn exists`() {
        val body = "p1\n\np2\n\np3"
        val rows = buildFlatChatItems(listOf(assistant("a1", textBlock("b", body)), user("u2"), assistant("a2", textBlock("c", "z"))))
        val md = rows.filterIsInstance<FlatChatItem.AssistantMarkdownBlock>().filter { it.messageId == "a1" }
        assertEquals(1, md.size)
        assertEquals("p1\n\np2\n\np3", md[0].rawText)
    }

    @Test
    fun `a later user message alone does not coalesce the previous reply`() {
        // The code comment talks about "a subsequent user turn" pushing the
        // reply into history, but the rule only looks for a later ASSISTANT
        // row. Pinned as the code behaves.
        val body = "p1\n\np2\n\np3"
        val rows = buildFlatChatItems(listOf(assistant("a1", textBlock("b", body)), user("u2")))
        assertEquals(3, rows.filterIsInstance<FlatChatItem.AssistantMarkdownBlock>().size)
    }

    @Test
    fun `a turn followed only by user and system rows still counts as the last turn`() {
        val body = "p1\n\np2"
        val rows = buildFlatChatItems(listOf(assistant("a1", textBlock("b", body)), user("u2"), sys("s")))
        assertEquals(2, rows.filterIsInstance<FlatChatItem.AssistantMarkdownBlock>().size)
    }

    @Test
    fun `only the last text block of the last turn stays fine-grained`() {
        val msg = assistant("a1", textBlock("b1", "x1\n\nx2"), tool("t"), textBlock("b2", "y1\n\ny2"))
        val md = buildFlatChatItems(listOf(msg)).filterIsInstance<FlatChatItem.AssistantMarkdownBlock>()
        assertEquals(listOf("mdblock:a1:b1:0", "mdblock:a1:b2:0", "mdblock:a1:b2:1"), md.map { it.key })
    }

    @Test
    fun `markdown rows carry streaming and last-fragment flags`() {
        val msg = assistant("a1", textBlock("b1", "x"), textBlock("b2", "y1\n\ny2"), streaming = true)
        val md = buildFlatChatItems(listOf(msg)).filterIsInstance<FlatChatItem.AssistantMarkdownBlock>()
        assertEquals(listOf(false, false, true), md.map { it.isLastBlockOfMessage })
        assertEquals(listOf(false, true, true), md.map { it.messageIsStreaming })
        assertEquals(listOf(false, false, true), md.map { it.isStreaming })
        assertEquals(listOf(0, 0, 1), md.map { it.blockIndex })
        // Copy-markdown body joins every non-empty text block.
        assertEquals("x\n\ny1\n\ny2", md[0].messageMarkdown)
    }

    @Test
    fun `message markdown falls back to the content when there are no text blocks`() {
        val legacy = assistant("a1", content = "legacy body")
        val rows = buildFlatChatItems(listOf(legacy))
        assertEquals(listOf("header:a1", "legacy:a1"), rows.map { it.key })
        val row = rows[1] as FlatChatItem.AssistantLegacyContent
        assertEquals("legacy body", row.content)
        assertEquals("legacy body", row.messageMarkdown)
    }

    @Test
    fun `empty text blocks render nothing`() {
        assertEquals(listOf("header:a1"), keys(listOf(assistant("a1", textBlock("b", "")))))
    }

    @Test
    fun `thinking rows know if they are the last thinking and the last block`() {
        val msg = assistant("a1", thinking("t1"), thinking("t2"), tool("x"), streaming = true, level = ThinkingLevel.HIGH)
        val th = buildFlatChatItems(listOf(msg)).filterIsInstance<FlatChatItem.AssistantThinking>()
        assertEquals(listOf(false, true), th.map { it.isLast })
        assertEquals(listOf(false, false), th.map { it.isLastBlockOverall })
        assertEquals(listOf(true, true), th.map { it.messageIsStreaming })
        assertEquals(ThinkingLevel.HIGH, th[0].messageThinkingLevel)
        val trailing = buildFlatChatItems(listOf(assistant("a2", thinking("only"))))
            .filterIsInstance<FlatChatItem.AssistantThinking>().single()
        assertTrue(trailing.isLastBlockOverall)
    }

    @Test
    fun `only the last cancelled tool offers retry, and every tool sees the pill list`() {
        val msg = assistant(
            "a1", tool("t1", ToolBlockStatus.CANCELLED), textBlock("x", "x"), tool("t2", ToolBlockStatus.CANCELLED), tool("t3"),
        )
        val tools = buildFlatChatItems(listOf(msg)).filterIsInstance<FlatChatItem.AssistantToolUse>()
        assertEquals(listOf(false, true, false), tools.map { it.isLastCancelled })
        assertEquals(listOf("t1", "t2", "t3"), tools[0].allToolBlocks.map { it.id })
    }

    @Test
    fun `typing shows while nothing visible has streamed yet`() {
        assertTrue("typing:a1" in keys(listOf(assistant("a1", streaming = true))))
        assertTrue("typing:a1" in keys(listOf(assistant("a1", textBlock("b", ""), streaming = true))))
        assertTrue("typing:a1" in keys(listOf(assistant("a1", info("i"), streaming = true))))
        assertFalse("typing:a1" in keys(listOf(assistant("a1", textBlock("b", "x"), streaming = true))))
        assertFalse("typing:a1" in keys(listOf(assistant("a1", tool("t"), streaming = true))))
        assertFalse("typing:a1" in keys(listOf(assistant("a1", streaming = true, content = "c"))))
        assertFalse("typing:a1" in keys(listOf(assistant("a1"))))
    }

    @Test
    fun `typing treats hidden thinking as not visible`() {
        assertTrue("typing:a1" in keys(listOf(assistant("a1", thinking("t"), streaming = true, level = ThinkingLevel.OFF))))
        assertFalse("typing:a1" in keys(listOf(assistant("a1", thinking("t"), streaming = true, level = ThinkingLevel.LOW))))
        assertFalse("typing:a1" in keys(listOf(assistant("a1", thinking("t"), streaming = true, level = null))))
    }

    @Test
    fun `typing also shows in the gap while awaiting the next response`() {
        assertTrue("typing:a1" in keys(listOf(assistant("a1", textBlock("b", "x"), streaming = true, awaiting = true))))
        assertFalse("typing:a1" in keys(listOf(assistant("a1", textBlock("b", "x"), awaiting = true))))
    }

    @Test
    fun `duplicate keys get a numeric suffix that also rewrites the message id`() {
        val rows = buildFlatChatItems(listOf(user("u1"), user("u1"), user("u1")))
        assertEquals(listOf("user:u1", "user:u1#2", "user:u1#3"), rows.map { it.key })
        assertEquals("u1#2", (rows[1] as FlatChatItem.UserBubble).message.id)
        val dupAssist = buildFlatChatItems(listOf(assistant("a", textBlock("b", "x")), assistant("a", textBlock("b", "x"))))
        assertEquals(listOf("header:a", "mdblock:a:b:0", "mdblock:a#2:b:0"), dupAssist.map { it.key })
    }

    @Test
    fun `seed keys continue the dedupe across a split build`() {
        val msgs = listOf(user("u1"), assistant("a1", textBlock("b", "x")), user("u1"))
        val full = buildFlatChatItems(msgs)
        val prefix = buildFlatChatItems(msgs.subList(0, 2))
        val suffix = buildFlatChatItems(msgs, fromIndex = 2, seedKeys = prefix.map { it.key }.toSet())
        assertEquals(full.map { it.key }, (prefix + suffix).map { it.key })
        assertEquals("user:u1#2", suffix.single().key)
    }

    @Test
    fun `a suffix build reads earlier messages for its neighbour rules`() {
        val msgs = listOf(user("u1"), user("u2"), assistant("a1", textBlock("b", "x")), assistant("a2", textBlock("c", "y")))
        val suffix = buildFlatChatItems(msgs, fromIndex = 1)
        assertTrue((suffix[0] as FlatChatItem.UserBubble).precededByUser)
        assertEquals(listOf("user:u2", "header:a1", "mdblock:a1:b:0", "mdblock:a2:c:0"), suffix.map { it.key })
    }

    @Test
    fun `cheap equality compares lengths and block identity, not text`() {
        val block = textBlock("b", "abc")
        val one = FlatChatItem.AssistantText("m", block, false, "xyz")
        assertEquals(one, FlatChatItem.AssistantText("m", block, false, "XYZ"))
        assertFalse(one == FlatChatItem.AssistantText("m", block.copy(), false, "xyz"))
        assertEquals(one.hashCode(), FlatChatItem.AssistantText("m", block, false, "QQQ").hashCode())
        val md = FlatChatItem.AssistantMarkdownBlock("m", "b", "aaa", 0, true, true, "mm")
        assertEquals(md, FlatChatItem.AssistantMarkdownBlock("m", "b", "bbb", 0, true, true, "nn"))
        assertFalse(md == FlatChatItem.AssistantMarkdownBlock("m", "b", "aaaa", 0, true, true, "mm"))
        val legacy = FlatChatItem.AssistantLegacyContent("m", "abc", false)
        assertEquals(legacy, FlatChatItem.AssistantLegacyContent("m", "xyz", false))
        assertEquals("text:m:b", one.key)
        assertEquals("text", one.contentType)
    }

    @Test
    fun `user bubble equality uses the whole message`() {
        val a = FlatChatItem.UserBubble(user("u", "x"))
        assertEquals(a, FlatChatItem.UserBubble(user("u", "x")))
        assertFalse(a == FlatChatItem.UserBubble(user("u", "y")))
        assertFalse(a == FlatChatItem.UserBubble(user("u", "x"), precededByUser = true))
    }

    @Test
    fun `streaming overlay returns the same list when idle`() {
        val msgs = listOf(user("u1"), assistant("a1"))
        assertSame(msgs, mergeStreamingOverlay(msgs, emptyMap()))
    }

    @Test
    fun `streaming overlay replaces only the live message`() {
        val u = user("u1")
        val msgs = listOf(u, assistant("a1", content = "old"))
        val delta = StreamingDelta(content = "new", toolBlocks = listOf(textBlock("b", "new")), isAwaitingModelResponse = true)
        val out = mergeStreamingOverlay(msgs, mapOf("a1" to delta, "zz" to delta))
        assertNotSame(msgs, out)
        assertSame(u, out[0])
        assertEquals("new", out[1].content)
        assertTrue(out[1].isStreaming)
        assertTrue(out[1].isAwaitingModelResponse)
        assertEquals(listOf("b"), out[1].toolBlocks.map { it.id })
    }
}
