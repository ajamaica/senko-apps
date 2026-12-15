package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Long pastes are stored as text files and shown as `[Pasted#N]` markers. This covers splitting a
 * message at its markers, recognising a stored paste among attachments, and the oversize threshold.
 */
class PasteMediaRefTest {

    private fun buffer(vararg entries: Pair<Int, String>) = entries.map { (id, text) -> PastedText(id, text) }

    private class Split(val chunks: List<PasteChunk>, val used: Set<Int>) {
        val texts get() = chunks.filterIsInstance<PasteChunk.Text>().map { it.value }
        val ids get() = chunks.filterIsInstance<PasteChunk.Pasted>().map { it.id }
    }

    private fun split(text: String, buffer: List<PastedText>) =
        splitPastePlaceholders(text, buffer).let { (chunks, used) -> Split(chunks, used) }

    private val markerPattern = Regex("""\[[Pp]asted#\d+]""")

    @Test
    fun `a marker splits the text around it`() {
        val s = split("before [Pasted#1] after", buffer(1 to "BODY"))
        assertEquals(listOf(PasteChunk.Text("before "), PasteChunk.Pasted(1), PasteChunk.Text(" after")), s.chunks)
        assertEquals(setOf(1), s.used)
    }

    @Test
    fun `a marker alone gives a single chunk`() {
        val s = split("[Pasted#1]", buffer(1 to "BODY"))
        assertEquals(listOf(PasteChunk.Pasted(1)), s.chunks)
        assertEquals(setOf(1), s.used)
    }

    @Test
    fun `several markers come back in order`() {
        val s = split("a [Pasted#1] b [Pasted#2] c", buffer(1 to "X", 2 to "Y"))
        assertEquals(listOf("a ", " b ", " c"), s.texts)
        assertEquals(listOf(1, 2), s.ids)
        assertEquals(setOf(1, 2), s.used)
    }

    @Test
    fun `adjacent markers leave no empty text between them`() {
        val s = split("[Pasted#1][Pasted#2]", buffer(1 to "X", 2 to "Y"))
        assertEquals(listOf(PasteChunk.Pasted(1), PasteChunk.Pasted(2)), s.chunks)
    }

    @Test
    fun `a repeated marker appears at each place but is used once`() {
        val s = split("[Pasted#1]/[Pasted#1]", buffer(1 to "A"))
        assertEquals(listOf(1, 1), s.ids)
        assertEquals(setOf(1), s.used)
    }

    @Test
    fun `anything that is not a known marker stays literal`() {
        val cases = listOf(
            "see [Pasted#99]" to buffer(1 to "BODY"),
            "[Pasted#1" to buffer(1 to "BODY"),
            "[Pasted#]" to buffer(1 to "BODY"),
            "[Pasted# 1]" to buffer(1 to "BODY"),
            "Pasted#1]" to buffer(1 to "BODY"),
            "plain message" to buffer(1 to "A"),
            "[Pasted#1]" to buffer(),
        )
        for ((text, entries) in cases) {
            val s = split(text, entries)
            assertEquals(text, listOf(PasteChunk.Text(text)), s.chunks)
            assertTrue(text, s.used.isEmpty())
        }
    }

    @Test
    fun `empty input gives no chunks`() {
        val s = split("", buffer(1 to "A"))
        assertTrue(s.chunks.isEmpty())
        assertTrue(s.used.isEmpty())
    }

    @Test
    fun `a lower-case marker is accepted`() {
        val s = split("a [pasted#1] b", buffer(1 to "BODY"))
        assertEquals(listOf(1), s.ids)
        assertEquals(setOf(1), s.used)
    }

    @Test
    fun `a marker inside a pasted body is not followed`() {
        val s = split("x [Pasted#1] y", buffer(1 to "body mentioning [Pasted#2] inline", 2 to "SHOULD-NOT-APPEAR"))
        assertEquals(listOf(1), s.ids)
        assertEquals(setOf(1), s.used)
    }

    @Test
    fun `only a plain-text file with the paste prefix is a stored paste`() {
        listOf(
            Triple("text/plain", "Pasted#3.txt", true),
            // An ordinary text attachment.
            Triple("text/plain", "notes.txt", false),
            Triple("text/plain", null, false),
            // The file name alone does not make a paste.
            Triple("application/pdf", "Pasted#1.txt", false),
            Triple("image/png", "Pasted#1.txt", false),
        ).forEach { (mime, name, pasted) -> assertEquals("$mime $name", pasted, PastedMedia.isPastedRef(mime, name)) }
    }

    @Test
    fun `a generated file name is recognised as a paste`() {
        assertEquals("Pasted#7.txt", PastedMedia.fileNameFor(7))
        assertTrue(PastedMedia.isPastedRef(PastedMedia.MIME, PastedMedia.fileNameFor(7)))
    }

    @Test
    fun `text past the file threshold counts as a long paste`() {
        val overFileThreshold = "中".repeat(PASTE_AS_FILE_THRESHOLD + 1)
        assertTrue(PASTE_AS_FILE_THRESHOLD > 1200)
        assertTrue(isLongPastedText(overFileThreshold))
    }

    @Test
    fun `the missing-file placeholder says what happened and is not a marker`() {
        val placeholder = PastedMedia.MISSING_PLACEHOLDER
        assertTrue(placeholder.contains("unavailable"))
        assertTrue(placeholder.contains("missing"))
        assertFalse(markerPattern.containsMatchIn(placeholder))
    }

    @Test
    fun `the model sees the full body in place of the marker`() {
        val (expanded, used) = expandPastePlaceholders("before [Pasted#1] after", buffer(1 to "FULL BODY"))
        assertEquals("before FULL BODY after", expanded)
        assertEquals(setOf(1), used)
        assertFalse(markerPattern.containsMatchIn(expanded))
    }

    @Test
    fun `the visible caption drops only the consumed markers`() {
        val text = "before [Pasted#1] after"
        val used = split(text, buffer(1 to "BODY")).used
        val caption = used.fold(text) { acc, id -> acc.replace(PastedText.placeholderFor(id), "") }.trim()
        assertEquals("before  after", caption)

        val unknown = "see [Pasted#99]"
        assertTrue(split(unknown, buffer(1 to "A")).used.isEmpty())
    }
}
