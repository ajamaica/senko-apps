package com.usesenko.app.ui.chat

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Folding a long paste into a `[Pasted#N]` marker in the composer, and expanding it again on send. */
class PastePlaceholderTest {

    private val longCjk = "中".repeat(1201)
    private val longEnglish = List(1001) { "word" }.joinToString(" ")

    private fun words(word: String, count: Int) = List(count) { word }.joinToString(" ")

    private fun field(text: String) = TextFieldValue(text, TextRange(text.length))

    private fun buffer(vararg entries: Pair<Int, String>) = entries.map { (id, text) -> PastedText(id, text) }

    /** Hands out marker 1, 2, 3… and remembers what it was given. */
    private class RecordingStash : (String) -> String {
        val received = mutableListOf<String>()
        override fun invoke(text: String): String {
            received += text
            return PastedText.placeholderFor(received.size)
        }
    }

    @Test
    fun `CJK text is long above 1200 characters`() {
        assertTrue(isLongPastedText("中".repeat(1201)))
        assertFalse(isLongPastedText("中".repeat(1200)))
    }

    @Test
    fun `Latin text is long above 1000 words`() {
        assertTrue(isLongPastedText(words("word", 1001)))
        assertFalse(isLongPastedText(words("word", 1000)))
        assertTrue(isLongPastedText(words("a", 1001)))
    }

    @Test
    fun `a few hundred long Latin words are not long however many characters`() {
        val text = words("internationalization", 300)
        assertTrue(text.length > 1200)
        assertFalse(isLongPastedText(text))
    }

    @Test
    fun `ordinary typing is left alone`() {
        val stash = RecordingStash()
        assertEquals("hello", foldLongPasteIfNeeded(field("hell"), field("hello"), stash).text)
        assertTrue(stash.received.isEmpty())
    }

    @Test
    fun `deleting a long text is left alone`() {
        val stash = RecordingStash()
        assertEquals("short", foldLongPasteIfNeeded(field(longCjk), field("short"), stash).text)
        assertTrue(stash.received.isEmpty())
    }

    @Test
    fun `a long paste into an empty field becomes a marker with the caret after it`() {
        val stash = RecordingStash()
        val result = foldLongPasteIfNeeded(field(""), field(longCjk), stash)
        assertEquals("[Pasted#1]", result.text)
        assertEquals(listOf(longCjk), stash.received)
        assertEquals(result.text.length, result.selection.start)
    }

    @Test
    fun `a paste between words takes its trailing space into the marker`() {
        val stash = RecordingStash()
        val result = foldLongPasteIfNeeded(field("before after"), field("before $longCjk after"), stash)
        assertEquals("before [Pasted#1]after", result.text)
        assertEquals(1, stash.received.size)
        assertTrue(stash.received.single().endsWith(" "))
    }

    @Test
    fun `a paste over a selection folds just the pasted text`() {
        val stash = RecordingStash()
        val result = foldLongPasteIfNeeded(field("keep OLD keep"), field("keep $longCjk keep"), stash)
        assertEquals("keep [Pasted#1] keep", result.text)
        assertEquals(listOf(longCjk), stash.received)
    }

    @Test
    fun `two pastes in a row get two markers`() {
        val stash = RecordingStash()
        val first = foldLongPasteIfNeeded(field(""), field(longCjk), stash)
        assertEquals("[Pasted#1]", first.text)
        val second = foldLongPasteIfNeeded(first, field(first.text + longEnglish), stash)
        assertEquals("[Pasted#1][Pasted#2]", second.text)
        assertEquals(2, stash.received.size)
    }

    @Test
    fun `known markers expand and unknown or damaged ones stay as typed`() {
        data class Case(val input: String, val entries: List<PastedText>, val expanded: String, val used: Set<Int>)
        val body = buffer(1 to "BODY")
        val cases = listOf(
            Case("a [Pasted#1] b", body, "a BODY b", setOf(1)),
            Case("see [Pasted#99]", body, "see [Pasted#99]", emptySet()),
            Case("[Pasted#1", body, "[Pasted#1", emptySet()),
            Case("[Pasted#]", body, "[Pasted#]", emptySet()),
            Case("[Pasted# 1]", body, "[Pasted# 1]", emptySet()),
            Case("[Pasted#-1]", body, "[Pasted#-1]", emptySet()),
            Case("Pasted#1]", body, "Pasted#1]", emptySet()),
            Case("a [pasted#1] b", body, "a BODY b", setOf(1)),
            Case("[Pasted#1] mid [Pasted#2]", buffer(1 to "A", 2 to "B"), "A mid B", setOf(1, 2)),
            Case("[Pasted#1]/[Pasted#1]", buffer(1 to "A"), "A/A", setOf(1)),
            Case("plain message", buffer(1 to "A"), "plain message", emptySet()),
            Case("[Pasted#1]", buffer(), "[Pasted#1]", emptySet()),
        )
        for (case in cases) {
            val (expanded, used) = expandPastePlaceholders(case.input, case.entries)
            assertEquals(case.input, case.expanded, expanded)
            assertEquals(case.input, case.used, used)
        }
    }

    @Test
    fun `a whole-text marker keeps the body's own whitespace`() {
        val (expanded, _) = expandPastePlaceholders("[Pasted#1]", buffer(1 to "  BODY  "))
        assertEquals("  BODY  ", expanded)
        assertEquals("BODY", expanded.trim())
    }

    @Test
    fun `expansion is a single pass`() {
        val (expanded, used) = expandPastePlaceholders(
            "x [Pasted#1] y",
            buffer(1 to "body mentioning [Pasted#2] inline", 2 to "SHOULD-NOT-APPEAR"),
        )
        assertEquals("x body mentioning [Pasted#2] inline y", expanded)
        assertEquals(setOf(1), used)
        assertFalse(expanded.contains("SHOULD-NOT-APPEAR"))
    }

    @Test
    fun `generated markers are capitalised`() {
        val generated = PastedText.placeholderFor(7)
        assertEquals("[Pasted#7]", generated)
        assertEquals(generated, PastedText(7, "x").placeholder)
    }

    @Test
    fun `the closing bracket keeps marker 2 apart from marker 20`() {
        val text = "a [Pasted#2] b [Pasted#20] c"
        assertEquals("a  b [Pasted#20] c", text.replaceFirst(PastedText.placeholderFor(2), ""))
        assertEquals(-1, "no markers here".indexOf(PastedText.placeholderFor(1)))
    }

    @Test
    fun `the preview is the first non-blank line, trimmed and short`() {
        assertEquals("first line", PastedText(1, "\n\n  first line  \nsecond line").preview)
        assertEquals(60, PastedText(1, "x".repeat(500)).preview.length)
        assertEquals("", PastedText(1, "\n\n   \n").preview)
    }
}
