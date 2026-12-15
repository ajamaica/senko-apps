package com.usesenko.app.ui.chat

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import org.junit.Assert.*
import org.junit.Test

class NativePasteBufferTest {
    @Test fun markerGrammarKeepsMalformedUnknownAndUnicodeDigitsLiteral() {
        val buffer = listOf(PastedText(1, "BODY"))
        val unchanged = listOf("[PASTED#1]", "[Pasted#+1]", "[Pasted#-1]", "[Pasted#١]", "[Pasted#１]", "[Pasted#2147483648]", "[Pasted#9]")
        unchanged.forEach { value -> assertEquals(value to emptySet<Int>(), expandPastePlaceholders(value, buffer)) }
        assertEquals("BODY/BODY" to setOf(1), expandPastePlaceholders("[Pasted#0001]/[pasted#1]", buffer))
    }
    @Test fun nestedBrokenMarkersDoNotHideLaterValidMarkersOrReexpandContent() {
        val buffer = listOf(PastedText(1, "old"), PastedText(1, "[Pasted#2]"), PastedText(2, "two"))
        val input = "[Pasted#x[Pasted#1] [Pasted#2]"
        assertEquals("[Pasted#x[Pasted#2] two" to setOf(1, 2), expandPastePlaceholders(input, buffer))
    }
    @Test fun changedEmojiIsNeverSplitBetweenTheComposerAndTheBuffer() {
        val old = TextFieldValue("\uD83D\uDE00")
        val addition = "\uD83D\uDE01" + "中".repeat(1201)
        var stored = ""
        val result = foldLongPasteIfNeeded(old, TextFieldValue(addition)) { stored = it; "[Pasted#1]" }
        assertEquals(addition, stored)
        assertEquals(TextFieldValue("[Pasted#1]", TextRange(10)), result)
    }
    @Test fun unchangedEditsRetainSelectionAndImeCompositionByIdentity() {
        val old = TextFieldValue("hello")
        val incoming = TextFieldValue("hello!", TextRange(2), TextRange(0, 3))
        assertSame(incoming, foldLongPasteIfNeeded(old, incoming) { error("short edit must not stash") })
        val deleting = TextFieldValue("hell", TextRange(1), TextRange(0, 2))
        assertSame(deleting, foldLongPasteIfNeeded(old, deleting) { error("deletion must not stash") })
    }
    @Test fun onlyTheContractWordSeparatorsAffectTheEnglishThreshold() {
        assertFalse(isLongPastedText(List(1001) { "word" }.joinToString("\u00a0")))
        assertTrue(isLongPastedText(List(1001) { "word" }.joinToString("\t\r\n ")))
        assertFalse(isLongPastedText("😀".repeat(600)))
        assertTrue(isLongPastedText("😀".repeat(601)))
    }
    @Test fun manyBrokenAndKnownMarkersPreserveTheWholeMessage() {
        val malformed = "[Pasted#" + "9".repeat(100) + "x"
        val text = (malformed + "[Pasted#1]").repeat(500)
        val (expanded, used) = expandPastePlaceholders(text, listOf(PastedText(1, "DATA")))
        assertEquals((malformed + "DATA").repeat(500), expanded)
        assertEquals(setOf(1), used)
    }
}
