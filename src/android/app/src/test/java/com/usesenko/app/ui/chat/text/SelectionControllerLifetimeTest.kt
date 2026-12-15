package com.usesenko.app.ui.chat.text

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.platform.ClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.IntSize
import com.usesenko.app.ui.chat.SelectionController
import com.usesenko.app.ui.chat.TextPosition
import com.usesenko.app.ui.chat.TextSelection
import com.usesenko.app.ui.chat.TextShard
import com.usesenko.app.ui.chat.TextShardId
import com.usesenko.app.ui.chat.text.MarkdownCharacterisationAdapter as A
import com.usesenko.app.ui.chat.trySetText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class SelectionControllerLifetimeTest {

    private fun id(message: String, n: Int = 0) = TextShardId(message, "mdblock:$message:$n")
    private val size = IntSize(300, 40)
    private fun shard(id: TextShardId, y: Float = 10f): TextShard = A.shard(id, "Some text here.", Offset(10f, y), size, false)

    private fun SelectionController.selectIn(id: TextShardId) {
        selection.value = TextSelection(TextPosition(id, 0), TextPosition(id, 4))
    }

    @Test
    fun `the dispose of an old registration keeps the newer one`() {
        val c = SelectionController()
        val old = shard(id("m"))
        val new = shard(id("m"))
        c.register(old)
        c.register(new)
        c.unregister(old)
        assertSame(new, c.currentShards()[id("m")])
        c.unregister(new)
        assertTrue(c.currentShards().isEmpty())
    }

    @Test
    fun `replacing a shard keeps its place in the registry`() {
        val c = SelectionController()
        c.register(shard(id("a")))
        c.register(shard(id("b")))
        c.register(shard(id("a")))
        assertEquals(listOf(id("a"), id("b")), c.currentShards().keys.toList())
    }

    @Test
    fun `selecting the same message again after a clear still finds its markdown`() {
        val c = SelectionController()
        c.register(shard(id("m")))
        c.rememberMessageMarkdown("m", "**Some** text")
        c.selectIn(id("m"))
        c.clearSelection()
        c.selectIn(id("m"))
        assertEquals("**Some** text", c.selectionMessageMarkdown())
    }

    @Test
    fun `a clear drops the markdown of messages no longer on screen`() {
        val c = SelectionController()
        c.register(shard(id("kept")))
        c.register(shard(id("gone")))
        c.rememberMessageMarkdown("kept", "kept md")
        c.rememberMessageMarkdown("gone", "gone md")
        c.unregister(id("gone"))
        c.clearSelection()
        c.register(shard(id("gone")))
        c.selectIn(id("gone"))
        assertNull(c.selectionMessageMarkdown())
        c.selectIn(id("kept"))
        assertEquals("kept md", c.selectionMessageMarkdown())
    }

    @Test
    fun `markdown survives while the selected text is off screen`() {
        val c = SelectionController()
        c.register(shard(id("m")))
        c.rememberMessageMarkdown("m", "source")
        c.selectIn(id("m"))
        c.unregister(id("m"))
        assertEquals("source", c.selectionMessageMarkdown())
    }

    @Test
    fun `a detached shard is not a drag target`() {
        val c = SelectionController()
        c.register(A.shard(id("detached"), "Gone text", Offset.Zero, IntSize.Zero, false))
        c.register(shard(id("live"), y = 400f))
        assertEquals(id("live"), c.hitTest(Offset(5f, 5f))?.shard)
    }

    @Test
    fun `no drag target when every shard is detached`() {
        val c = SelectionController()
        c.register(A.shard(id("detached"), "Gone text", Offset.Zero, IntSize.Zero, false))
        assertNull(c.hitTest(Offset(5f, 5f)))
    }

    private class FakeClipboard(private val failure: RuntimeException? = null) : ClipboardManager {
        var stored: AnnotatedString? = null
        override fun setText(annotatedString: AnnotatedString) {
            failure?.let { throw it }
            stored = annotatedString
        }
        override fun getText(): AnnotatedString? = stored
    }

    @Test
    fun `a selection too large for the clipboard reports instead of crashing`() {
        var reported: RuntimeException? = null
        assertFalse(FakeClipboard(RuntimeException("TransactionTooLarge")).trySetText("x") { reported = it })
        assertNotNull(reported)
    }

    @Test
    fun `a normal copy lands on the clipboard`() {
        val clipboard = FakeClipboard()
        assertTrue(clipboard.trySetText("hello"))
        assertEquals("hello", clipboard.stored?.text)
    }
}
