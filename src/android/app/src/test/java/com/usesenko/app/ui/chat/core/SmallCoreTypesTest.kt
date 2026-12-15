package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.model.ThinkingLevel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SmallCoreTypesTest {

    // ── DraftSessionKey ───────────────────────────────────────────────────

    @Test
    fun `draft keys`() {
        assertEquals(DraftSessionKey(true, null, null), DraftSessionKey.parse("__new__abc"))
        assertEquals(DraftSessionKey(true, "g1", null), DraftSessionKey.parse("__new__abc__grp__g1"))
        assertEquals(DraftSessionKey(true, null, "f1"), DraftSessionKey.parse("__new__abc__fld__f1"))
        assertEquals(DraftSessionKey(true, "g1", "f1"), DraftSessionKey.parse("__new__abc__grp__g1__fld__f1"))
        assertEquals(DraftSessionKey(true, "g1", "f1"), DraftSessionKey.parse("__new__abc__fld__f1__grp__g1"))
        assertEquals(DraftSessionKey(true, null, null), DraftSessionKey.parse("__new__abc__grp__"))
        assertEquals(DraftSessionKey(false, null, null), DraftSessionKey.parse("1a6577c8-9ee6"))
        // Markers are honoured even on a persisted-looking id (pinned).
        assertEquals(DraftSessionKey(false, "g", null), DraftSessionKey.parse("x__grp__g"))
    }

    // ── PauseBadgeStamp ───────────────────────────────────────────────────

    @Test
    fun `a live interruption re-stamps`() {
        val s = PauseBadgeStamp()
        s.markLive()
        assertFalse(s.consumeIsRedetection())
    }

    @Test
    fun `a re-detection keeps the old stamp once`() {
        val s = PauseBadgeStamp()
        s.markRedetection()
        assertTrue(s.consumeIsRedetection())
        assertFalse(s.consumeIsRedetection())
    }

    @Test
    fun `a live interruption cancels an unconsumed re-detection`() {
        val s = PauseBadgeStamp()
        s.markRedetection()
        s.markLive()
        assertFalse(s.consumeIsRedetection())
    }

    @Test
    fun `several re-detections are consumed by one emission`() {
        val s = PauseBadgeStamp()
        s.markRedetection()
        s.markRedetection()
        assertTrue(s.consumeIsRedetection())
        assertFalse(s.consumeIsRedetection())
    }

    // ── ThinkingLevelMenu ─────────────────────────────────────────────────

    @Test
    fun `thinking levels up to the ceiling without off`() {
        assertEquals(listOf(ThinkingLevel.LOW, ThinkingLevel.MEDIUM, ThinkingLevel.HIGH), ThinkingLevelMenu.offered(ThinkingLevel.HIGH))
        assertEquals(emptyList<ThinkingLevel>(), ThinkingLevelMenu.offered(ThinkingLevel.OFF))
        assertEquals(6, ThinkingLevelMenu.offered(ThinkingLevel.ULTRA).size)
    }

    @Test
    fun `thinking ceiling precedence`() {
        assertEquals(ThinkingLevel.LOW, ThinkingLevelMenu.ceiling(ThinkingLevel.LOW, ThinkingLevel.MAX))
        assertEquals(ThinkingLevel.MAX, ThinkingLevelMenu.ceiling(null, ThinkingLevel.MAX))
        assertEquals(ThinkingLevel.XHIGH, ThinkingLevelMenu.ceiling(null, null))
    }

    // ── SelectionEdit ─────────────────────────────────────────────────────

    @Test
    fun `selection replacement detection`() {
        assertEquals(SelectionEdit.Replacement("石塘", "食堂"), SelectionEdit.replacement("我们约在石塘见面", 4, 6, "我们约在食堂见面"))
        assertEquals(SelectionEdit.Replacement("bad", "good"), SelectionEdit.replacement("a bad day", 5, 2, "a good day"))
        assertNull(SelectionEdit.replacement("abc", 1, 1, "axbc"))
        assertNull(SelectionEdit.replacement("a   b", 1, 4, "axb"))
        assertNull(SelectionEdit.replacement("abc", 1, 2, "ac"))
        assertNull(SelectionEdit.replacement("abc", 1, 2, "abc"))
        assertNull(SelectionEdit.replacement("abc", 1, 2, "zzz"))
        assertNull(SelectionEdit.replacement("abc", 0, 9, "x"))
        assertNull(SelectionEdit.replacement("abc", -1, 2, "x"))
    }

    @Test
    fun `overlapping prefix and suffix are rejected`() {
        // "aa" → "a": head "a" and tail "" both match, but nothing was inserted.
        assertNull(SelectionEdit.replacement("aa", 1, 2, "a"))
    }

    // ── CompactionBudget / ComposerText / ToolCallPreflight spot checks ───

    @Test
    fun `compaction budget`() {
        assertEquals(90_000L, CompactionBudget.timeoutMsFor(9_999))
        assertEquals(120_000L, CompactionBudget.timeoutMsFor(10_000))
        assertEquals(300_000L, CompactionBudget.timeoutMsFor(Int.MAX_VALUE))
        assertFalse(CompactionBudget.shouldSplitOnError(com.usesenko.app.data.model.LLMError.RateLimited()))
        assertTrue(CompactionBudget.shouldSplitOnError(com.usesenko.app.data.model.LLMError.Unknown(null)))
    }

    @Test
    fun `composer snippet and prompt-safe text`() {
        assertEquals("x ", ComposerText.appendSnippet(" \n", " x "))
        assertEquals("a x ", ComposerText.appendSnippet("a", "x"))
        assertNull(ComposerText.appendSnippet("a", " "))
        assertEquals("a b", ComposerText.promptSafe("a \"b\";", 10))
        assertEquals("ab", ComposerText.promptSafe("a‮b", 10))
        assertEquals("abc", ComposerText.promptSafe("abc def", 4))
    }
}
