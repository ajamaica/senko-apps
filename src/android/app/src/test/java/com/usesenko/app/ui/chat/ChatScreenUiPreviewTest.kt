package com.usesenko.app.ui.chat

import com.usesenko.app.ui.preview.WebViewHolder
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The screen owns its HTML preview's WebView until the preview is dismissed or the screen goes. */
class ChatScreenUiPreviewTest {

    private val ui = ChatScreenUi()
    private val holder = ChatVmHarness.allocate(WebViewHolder::class.java)
    private val destroyed = mutableListOf<WebViewHolder>()

    private fun show(fullscreen: Boolean) {
        ui.htmlPreview = ChatScreenUi.HtmlPreview(holder, "Page", fullscreen)
    }

    @Test
    fun `the screen leaving destroys an open preview's web view once`() {
        show(fullscreen = false)
        ui.release(destroyed::add)
        ui.release(destroyed::add)
        assertEquals(listOf(holder), destroyed)
        assertNull(ui.htmlPreview)
    }

    @Test
    fun `a fullscreen preview is destroyed the same way`() {
        show(fullscreen = true)
        ui.release(destroyed::add)
        assertEquals(listOf(holder), destroyed)
    }

    @Test
    fun `switching between sheet and fullscreen keeps the one holder alive`() {
        show(fullscreen = false)
        show(fullscreen = true)
        show(fullscreen = false)
        assertSame(holder, ui.htmlPreview?.holder)
        assertTrue(destroyed.isEmpty())
        ui.release(destroyed::add)
        assertEquals(listOf(holder), destroyed)
    }

    @Test
    fun `a screen without a preview has nothing to destroy`() {
        ui.release(destroyed::add)
        assertTrue(destroyed.isEmpty())
    }

    @Test
    fun `a link arriving after the screen left opens nothing`() {
        ui.release(destroyed::add)
        ui.openHtml(ContextStub, File("page.html"), "Page")
        assertNull(ui.htmlPreview)
    }

    private val ContextStub get() = ChatVmHarness.allocate(android.content.ContextWrapper::class.java)
}
