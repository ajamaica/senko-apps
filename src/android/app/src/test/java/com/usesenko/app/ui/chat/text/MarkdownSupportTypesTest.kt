package com.usesenko.app.ui.chat.text

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The small pure types behind the renderer: fragments, the budget LRU, policies, clipboard text. */
class MarkdownSupportTypesTest {

    @Test
    fun `fragments split at blank lines and fences only`() {
        assertEquals(listOf("a\nb", "c"), MarkdownFragments.split("a\nb\n\n\nc\n"))
        assertEquals(listOf("p", "```\nx\n\ny\n```", "q"), MarkdownFragments.split("p\n```\nx\n\ny\n```\nq"))
        assertEquals(listOf("~~~\nx", "y\n~~~"), MarkdownFragments.split("~~~\nx\n\ny\n~~~"))
        assertEquals(emptyList<String>(), MarkdownFragments.split(""))
    }

    @Test
    fun `coalescing joins prose under the budget and keeps fences alone`() {
        val joined = MarkdownFragments.coalesce(listOf("aa", "bb", "```\nc\n```", "dd", "e".repeat(10)), maxChars = 9)
        assertEquals(listOf("aa\n\nbb", "```\nc\n```", "dd", "eeeeeeeeee"), joined)
        val one = listOf("x")
        assertTrue(MarkdownFragments.coalesce(one) === one)
    }

    @Test
    fun `budget lru evicts eldest first and refreshes on read`() {
        val lru = BudgetLru<String, Int>(budget = 10, minEntries = 1) { _, v -> v.toLong() }
        lru["a"] = 4
        lru["b"] = 4
        assertEquals(4, lru["a"]) // a is now newest
        lru["c"] = 4
        assertNull(lru["b"])
        assertEquals(8L, lru.total)
        lru["c"] = 1 // replacing adjusts the total
        assertEquals(5L, lru.total)
        lru["big"] = 50 // over budget alone: kept, because one entry must survive
        assertEquals(1, lru.size)
        assertEquals(50, lru["big"])
    }

    @Test
    fun `with no minimum an oversized entry is dropped too, like android LruCache`() {
        val lru = BudgetLru<String, Int>(budget = 10, minEntries = 0) { _, v -> v.toLong() }
        lru["a"] = 3
        lru["big"] = 50
        assertEquals(0, lru.size)
        assertEquals(0L, lru.total)
        lru["c"] = 2
        assertEquals(2, lru.remove("c"))
        assertEquals(0L, lru.total)
    }

    @Test
    fun `render policy thresholds`() {
        assertFalse(MarkdownRenderPolicy.degradesLive("x".repeat(8_000)))
        assertTrue(MarkdownRenderPolicy.degradesLive("x".repeat(8_001)))
        assertEquals(3_001, MarkdownRenderPolicy.liveTail("y".repeat(9_000)).length)
        assertTrue(MarkdownRenderPolicy.liveTail("abc").startsWith("…"))
        assertFalse(MarkdownRenderPolicy.handsOffLiveParse("z".repeat(2_000)))
        assertTrue(MarkdownRenderPolicy.handsOffLiveParse("z".repeat(2_001)))
        assertEquals(4_000, MarkdownRenderPolicy.preview("q".repeat(5_000)).length)
        assertEquals("3:---", MarkdownRenderPolicy.documentKey(3, MdBlock.HorizontalRule("---")))
    }

    @Test
    fun `table columns are capped at five viewports and the last one fills the rest`() {
        val intrinsic = listOf(10, 20, 30, 5, 99_999, 1)
        val widths = TableLayout.columnWidths({ intrinsic[it] }, intrinsic.size, rows = 2, columns = 3, viewportPx = 100)
        assertEquals(listOf(10, 100 * 5, 30), widths.toList())
        val narrow = TableLayout.columnWidths({ 10 }, 2, rows = 1, columns = 2, viewportPx = 100)
        assertEquals(listOf(10, 90), narrow.toList())
        assertEquals(3, TableLayout.columnCount(listOf("a"), listOf(listOf("1", "2", "3"))))
        assertEquals(listOf(listOf("1")), TableLayout.allRows(emptyList(), listOf(listOf("1"))))
        assertEquals("m/s/tbl:a|b", TableLayout.scrollKey("m", "s", listOf("a", "b")))
    }

    @Test
    fun `media paths`() {
        assertEquals("attachments/a b.mp4", MarkdownMedia.senkoPath("senko://attachments/a%20b.mp4?x"))
        assertNull(MarkdownMedia.senkoPath("file:///x"))
        assertEquals("/var/senko/workspace/x", MarkdownMedia.sandboxPath("workspace/x"))
        assertEquals("workspace" to "x.png", MarkdownMedia.fallbackParts("workspace/sub/x.png"))
        assertEquals("attachments" to "x.png", MarkdownMedia.fallbackParts("x.png"))
    }

    @Test
    fun `plain text keeps content and drops markers`() {
        assertEquals("Title\n• item\n2. two\nquote\n\na | b", MarkdownPlainText.toPlain("# Title\n- item\n2. two\n> quote\n---\n|---|---|\na | b"))
        assertEquals("keep **this**", MarkdownPlainText.toPlain("```\nkeep **this**\n```"))
    }

    @Test
    fun `html escapes text but not code twice`() {
        assertEquals(
            "<html><body><p>a &lt;b&gt; <code>&lt;x&gt;</code> <strong>s</strong></p><ul><li>i</li></ul></body></html>",
            MarkdownPlainText.toHtml("a <b> `<x>` **s**\n- i"),
        )
        assertEquals("<html><body><pre><code class=\"language-kt\">val a = 1</code></pre></body></html>", MarkdownPlainText.toHtml("```kt\nval a = 1\n```"))
    }
}
