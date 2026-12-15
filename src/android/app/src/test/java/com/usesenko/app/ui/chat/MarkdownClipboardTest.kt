package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class MarkdownClipboardTest {
    @Test fun `a clipboard failure is survived`() {
        assertFalse(MarkdownClipboard.surviveClipboardFailure { throw RuntimeException("data parcel size too large") })
    }

    @Test fun `a working clipboard reports success`() {
        var wrote = false
        assertTrue(MarkdownClipboard.surviveClipboardFailure { wrote = true })
        assertTrue(wrote)
    }

    @Test fun `a written clip reports success`() {
        val written = mutableListOf<String>()
        assertTrue(MarkdownClipboard.deliver<String>(written::add) { "reply" })
        assertEquals(listOf("reply"), written)
    }

    @Test fun `a refused write reports failure so no copied state shows`() {
        val refuse: (String) -> Unit = { throw RuntimeException("data parcel size too large") }
        assertFalse(MarkdownClipboard.deliver(refuse) { "reply" })
    }

    @Test fun `no clipboard service reports failure and builds no clip`() {
        assertFalse(MarkdownClipboard.deliver<String>(null) { error("must not build") })
    }

    @Test fun `a clip that fails to build reports failure`() {
        assertFalse(MarkdownClipboard.deliver<String>({ }) { throw IllegalStateException("bad markdown") })
    }
}
