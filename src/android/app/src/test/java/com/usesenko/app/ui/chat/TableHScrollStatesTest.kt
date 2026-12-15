package com.usesenko.app.ui.chat

import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Test

/** A wide table keeps its sideways scroll position while the chat list recycles its row. */
class TableHScrollStatesTest {

    private fun key(message: String, shard: String, vararg headers: String) =
        "$message/$shard/tbl:${headers.joinToString("|")}"

    @Test
    fun `the same table gets the same scroll state`() {
        val k = key("scroll-same", "s0", "Name", "Qty", "Price")
        assertSame(TableHScrollStates.stateFor(k), TableHScrollStates.stateFor(k))
    }

    @Test
    fun `different tables get their own scroll states`() {
        val a = TableHScrollStates.stateFor(key("scroll-m1", "s0", "A", "B"))
        val b = TableHScrollStates.stateFor(key("scroll-m1", "s1", "A", "B"))
        val c = TableHScrollStates.stateFor(key("scroll-m2", "s0", "A", "B"))
        assertNotSame(a, b)
        assertNotSame(a, c)
        assertNotSame(b, c)
    }

    @Test
    fun `a table in use survives a flood of other tables`() {
        val hot = key("scroll-hot", "s0", "H")
        val original = TableHScrollStates.stateFor(hot)
        repeat(200) { i ->
            TableHScrollStates.stateFor(key("scroll-flood$i", "s0", "F"))
            TableHScrollStates.stateFor(hot)
        }
        assertSame(original, TableHScrollStates.stateFor(hot))
    }
}
