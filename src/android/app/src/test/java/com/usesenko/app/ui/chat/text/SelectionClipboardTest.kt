package com.usesenko.app.ui.chat.text

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SelectionClipboardTest {

    private class FakeSlot(var clip: String?) : ClipSlot<String> {
        var failOnRead = false
        var failOnClear = false
        var failOnWrite = false
        val writes = ArrayList<String>()

        override fun read(): String? = if (failOnRead) throw SecurityException("no access") else clip
        override fun readText(): String? = clip
        override fun write(clip: String) {
            if (failOnWrite) throw IllegalStateException("too large")
            writes += clip
            this.clip = clip
        }
        override fun clear() {
            if (failOnClear) throw SecurityException("no access")
            clip = null
        }
    }

    @Test
    fun `an empty clipboard ends empty, not holding the selection`() {
        val slot = FakeSlot(null)
        assertEquals("picked", SelectionClipboard.selectedText(slot) { slot.clip = "picked" })
        assertNull(slot.clip)
    }

    @Test
    fun `the user's clip comes back after the read`() {
        val slot = FakeSlot("mine")
        assertEquals("picked", SelectionClipboard.selectedText(slot) { slot.clip = "picked" })
        assertEquals("mine", slot.clip)
    }

    @Test
    fun `a copy that does nothing does not read out the user's clip`() {
        val slot = FakeSlot("private note")
        assertNull(SelectionClipboard.selectedText(slot) {})
        assertEquals("private note", slot.clip)
    }

    @Test
    fun `the text is trimmed and blank counts as nothing`() {
        val slot = FakeSlot(null)
        assertEquals("a b", SelectionClipboard.selectedText(slot) { slot.clip = "  a b\n" })
        assertNull(SelectionClipboard.selectedText(slot) { slot.clip = " \n " })
    }

    @Test
    fun `a throwing copy still restores and reports`() {
        val slot = FakeSlot("mine")
        val reported = ArrayList<RuntimeException>()
        assertNull(SelectionClipboard.selectedText(slot, reported::add) { error("boom") })
        assertEquals("mine", slot.clip)
        assertEquals(1, reported.size)
    }

    @Test
    fun `a clipboard that can't be read is not touched`() {
        val slot = FakeSlot("mine").apply { failOnRead = true }
        var copied = false
        assertNull(SelectionClipboard.selectedText(slot) { copied = true })
        assertEquals(false, copied)
        assertEquals("mine", slot.clip)
    }

    @Test
    fun `a clipboard that can't be cleared gives no text, since it would be the old clip`() {
        val slot = FakeSlot("mine").apply { failOnClear = true }
        var copied = false
        assertNull(SelectionClipboard.selectedText(slot) { copied = true })
        assertEquals(false, copied)
        assertEquals("mine", slot.clip)
    }

    @Test
    fun `a failing restore does not throw and still returns the text`() {
        val slot = FakeSlot("mine").apply { failOnWrite = true }
        val reported = ArrayList<RuntimeException>()
        assertEquals("picked", SelectionClipboard.selectedText(slot, reported::add) { slot.clip = "picked" })
        assertEquals(1, reported.size)
    }

    @Test
    fun `a successful write is confirmed`() {
        var confirmed = 0
        SelectionClipboard.confirmWrite(write = { true }, report = {}) { confirmed++ }
        assertEquals(1, confirmed)
    }

    @Test
    fun `a write that reports failure is not confirmed`() {
        var confirmed = 0
        SelectionClipboard.confirmWrite(write = { false }, report = {}) { confirmed++ }
        assertEquals(0, confirmed)
    }

    @Test
    fun `a write that throws is reported and not confirmed`() {
        var confirmed = 0
        val reported = ArrayList<RuntimeException>()
        SelectionClipboard.confirmWrite(write = { error("too large") }, report = { reported += it }) { confirmed++ }
        assertEquals(0, confirmed)
        assertEquals(1, reported.size)
    }
}
