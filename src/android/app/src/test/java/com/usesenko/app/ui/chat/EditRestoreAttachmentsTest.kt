package com.usesenko.app.ui.chat

import android.net.TestUri
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Editing a sent message puts its attachments back in the composer: images first, then files, each
 * under its stored name. Driven through [editMessage] on a view model with only its state installed.
 */
class EditRestoreAttachmentsTest {

    private data class Restored(val name: String, val uri: String, val isImage: Boolean)

    private fun restore(images: List<String>, files: List<String>, names: List<String>): List<InputAttachment> {
        val message = ChatMessage(
            id = "msg-1",
            role = "user",
            content = "look at these",
            imageUris = images.map(::TestUri),
            attachmentUris = files.map(::TestUri),
            attachmentNames = names,
        )
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "_isStreaming", MutableStateFlow(false))
        ChatVmHarness.set(vm, "_messages", MutableStateFlow(listOf(message)))
        ChatVmHarness.set(vm, "_attachments", MutableStateFlow(emptyList<InputAttachment>()))
        ChatVmHarness.set(vm, "_editingMessageId", MutableStateFlow<String?>(null))

        assertEquals("look at these", vm.editMessage("msg-1"))
        return vm._attachments.value
    }

    private fun summary(restored: List<InputAttachment>) =
        restored.map { Restored(it.fileName, it.uri.toString(), it.kind == InputAttachment.Kind.IMAGE) }

    @Test
    fun `a single image comes back under its stored name`() {
        val restored = summary(restore(listOf("file:///m/red.png"), emptyList(), listOf("red.png")))
        assertEquals(listOf(Restored("red.png", "file:///m/red.png", true)), restored)
    }

    @Test
    fun `a message without attachments restores nothing`() {
        assertTrue(restore(emptyList(), emptyList(), emptyList()).isEmpty())
    }

    @Test
    fun `images come first, then files, each name matched to its own uri`() {
        val restored = summary(
            restore(
                images = listOf("file:///m/a.png", "file:///m/b.jpg"),
                files = listOf("file:///m/c.pdf", "file:///m/d.txt"),
                names = listOf("a.png", "b.jpg", "c.pdf", "d.txt"),
            ),
        )
        val expected = listOf(
            Restored("a.png", "file:///m/a.png", true),
            Restored("b.jpg", "file:///m/b.jpg", true),
            Restored("c.pdf", "file:///m/c.pdf", false),
            Restored("d.txt", "file:///m/d.txt", false),
        )
        assertEquals(expected, restored)
    }

    @Test
    fun `a file with no images before it takes the first name`() {
        val restored = summary(restore(emptyList(), listOf("file:///m/notes.pdf"), listOf("notes.pdf")))
        assertEquals(listOf(Restored("notes.pdf", "file:///m/notes.pdf", false)), restored)
    }

    @Test
    fun `a missing name falls back to the file name in the uri`() {
        val restored = restore(listOf("file:///m/a.png", "file:///m/b.png"), emptyList(), listOf("a.png"))
        assertEquals(listOf("a.png", "b.png"), restored.map { it.fileName })
    }

    @Test
    fun `with no stored names every entry is named from its uri`() {
        val restored = restore(listOf("file:///m/photo.jpg"), listOf("file:///m/doc.pdf"), emptyList())
        assertEquals(listOf("photo.jpg", "doc.pdf"), restored.map { it.fileName })
    }

    // In JVM tests the platform MIME lookup returns nothing, so this checks which fallback each kind gets.
    @Test
    fun `a name with no known type gets the generic type for its kind`() {
        val image = restore(listOf("file:///m/screenshot"), emptyList(), listOf("screenshot")).single()
        assertEquals("image/*", image.mimeType)

        val file = restore(emptyList(), listOf("file:///m/archive.zzz"), listOf("archive.zzz")).single()
        assertEquals("application/octet-stream", file.mimeType)
    }
}
