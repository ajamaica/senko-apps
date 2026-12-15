package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A preview restored after the screen is recreated keeps whose it was: the user's stays the user's. */
class OpenLinkPreviewOriginTest {
    @Test fun theOriginIsSavedWithTheAddress() {
        val users = ChatScreenUi().apply { previewFromRecord = false; previewUrl = "https://made-up.example/a" }
        OpenLinkPreviews.save("chat-a", users)
        val restored = ChatScreenUi().also { OpenLinkPreviews.restore("chat-a", it) }
        assertEquals("https://made-up.example/a", restored.previewUrl)
        assertFalse(restored.previewFromRecord)

        val records = ChatScreenUi().apply { previewFromRecord = true; previewUrl = "https://made-up.example/b" }
        OpenLinkPreviews.save("chat-b", records)
        assertTrue(ChatScreenUi().also { OpenLinkPreviews.restore("chat-b", it) }.previewFromRecord)

        OpenLinkPreviews.remove("chat-a"); OpenLinkPreviews.remove("chat-b")
        assertNull(ChatScreenUi().also { OpenLinkPreviews.restore("chat-a", it) }.previewUrl)
    }
}
