package com.usesenko.app.ui.chat.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class SessionKeyTableTest {

    private var made = 0
    private val table = SessionKeyTable { Any().also { made++ } }

    @Test
    fun `values are created once per canonical id`() {
        val a = table.obtain("a")
        assertSame(a, table.obtain("a"))
        assertEquals(1, made)
        assertTrue(table.contains("a"))
        assertFalse(table.contains("b"))
    }

    @Test
    fun `promotion moves the value and aliases the draft`() {
        val v = table.obtain("__new__1")
        assertTrue(table.promote("__new__1", "real"))
        assertEquals("real", table.canonical("__new__1"))
        assertSame(v, table.obtain("real"))
        assertSame(v, table.obtain("__new__1"))
        assertEquals(1, table.size)
    }

    @Test
    fun `promotion onto an existing value replaces it`() {
        // Pinned edge: the persisted id's own value (if any) is overwritten.
        val draft = table.obtain("d")
        val existing = table.obtain("p")
        table.promote("d", "p")
        assertSame(draft, table.obtain("p"))
        assertNotSame(existing, table.obtain("p"))
    }

    @Test
    fun `promoting to itself changes nothing`() {
        assertFalse(table.promote("x", "x"))
        assertEquals("x", table.canonical("x"))
    }

    @Test
    fun `eviction drops every alias of the canonical id`() {
        val v = table.obtain("d1")
        table.promote("d1", "p")
        table.promote("d2", "p")
        assertSame(v, table.evict("d2"))
        assertEquals("d1", table.canonical("d1"))
        assertEquals("d2", table.canonical("d2"))
        assertNull(table.evict("p"))
        assertEquals(0, table.size)
    }

    @Test
    fun `aliases are not followed transitively`() {
        table.promote("a", "b")
        table.promote("b", "c")
        assertEquals("b", table.canonical("a"))
    }

    @Test
    fun `transfer claim verdicts`() {
        val same: (String) -> String = { it }
        assertEquals(TransferClaim.Verdict.CLAIM, TransferClaim.verdict(1_000, 1_000, "t", "t", same))
        assertEquals(TransferClaim.Verdict.CLAIM, TransferClaim.verdict(300_000, 0, "t", "t", same))
        assertEquals(TransferClaim.Verdict.EXPIRED, TransferClaim.verdict(300_001, 0, "t", "t", same))
        assertEquals(TransferClaim.Verdict.EXPIRED, TransferClaim.verdict(300_001, 0, "t", "other", same))
        assertEquals(TransferClaim.Verdict.NOT_MINE, TransferClaim.verdict(0, 0, "t", "other", same))
        val alias: (String) -> String = { if (it == "draft") "real" else it }
        assertEquals(TransferClaim.Verdict.CLAIM, TransferClaim.verdict(0, 0, "draft", "real", alias))
        assertEquals(TransferClaim.Verdict.CLAIM, TransferClaim.verdict(0, 0, "real", "draft", alias))
    }
}
