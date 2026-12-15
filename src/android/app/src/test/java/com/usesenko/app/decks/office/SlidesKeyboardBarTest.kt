package com.usesenko.app.decks.office

import com.usesenko.app.decks.office.SlidesKeyboardBarItems.Span
import com.usesenko.app.decks.office.SlidesKeyboardBarItems.Style
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The keyboard bar's rules (ruling 13 and the iOS review rounds): items, local B/I/U/S, mixed ranges, paragraphs. */
class SlidesKeyboardBarTest {
    @Test fun theItemsAreTheBarsSixFormatsInOrder() {
        assertEquals(listOf("bold", "italic", "underline", "strike", "bullets", "numbering"), SlidesKeyboardBarItems.ITEMS.map { it.first })
        assertEquals(listOf("format.bold", "format.italic", "format.underline", "format.strikethrough", "format.bullets", "format.numbering"),
            SlidesKeyboardBarItems.ITEMS.map { it.second })
    }

    // "Bold plain": "Bold" bold and underlined over "Bo" only.
    private val spans = listOf(Span(Style.BOLD, 0, 4), Span(Style.UNDERLINE, 0, 2))

    @Test fun aCaretReadsTheCharacterBeforeIt() {
        assertTrue(SlidesKeyboardBarItems.local(10, spans, 2, 0)!!.bold)
        assertTrue("at the start, the first character", SlidesKeyboardBarItems.local(10, spans, 0, 0)!!.bold)
        assertFalse(SlidesKeyboardBarItems.local(10, spans, 7, 0)!!.bold)
        assertTrue("after the last bold character", SlidesKeyboardBarItems.local(10, spans, 4, 0)!!.bold)
        assertFalse(SlidesKeyboardBarItems.local(10, spans, 5, 0)!!.bold)
    }

    @Test fun aRangeIsOnOnlyWhenAllOfItHasTheFormat() {
        val word = SlidesKeyboardBarItems.local(10, spans, 0, 4)!!
        assertTrue(word.bold); assertFalse("underline covers only half the word", word.underline)
        assertFalse("a half-bold range is Off", SlidesKeyboardBarItems.local(10, spans, 0, 10)!!.bold)
        // Two touching spans cover the range between them.
        assertTrue(SlidesKeyboardBarItems.local(10, listOf(Span(Style.ITALIC, 0, 5), Span(Style.ITALIC, 5, 10)), 0, 10)!!.italic)
        assertFalse(SlidesKeyboardBarItems.local(10, listOf(Span(Style.ITALIC, 0, 4), Span(Style.ITALIC, 5, 10)), 0, 10)!!.italic)
    }

    @Test fun emptyTextKeepsTheEnginesFormat() {
        assertNull(SlidesKeyboardBarItems.local(0, emptyList(), 0, 0))
        val engine = SlideSelectionFormat(bold = true, bullets = true)
        assertEquals(engine, SlidesKeyboardBarItems.shown(engine, null))
    }

    @Test fun theShownFormatTakesBoldItalicUnderlineStrikeFromTheTextAndListsFromTheEngine() {
        val engine = SlideSelectionFormat(bold = true, italic = true, bullets = true, numbering = false)
        val shown = SlidesKeyboardBarItems.shown(engine, SlidesKeyboardBarItems.local(10, spans, 0, 10))
        assertFalse(shown.bold); assertFalse(shown.italic); assertTrue(shown.bullets); assertFalse(shown.numbering)
    }

    @Test fun aButtonAsksForTheOppositeOfWhatItShows() {
        assertTrue(SlidesKeyboardBarItems.turnsOn("format.bold", SlideSelectionFormat(bold = false)))
        assertFalse(SlidesKeyboardBarItems.turnsOn("format.bold", SlideSelectionFormat(bold = true)))
        assertFalse(SlidesKeyboardBarItems.turnsOn("format.numbering", SlideSelectionFormat(numbering = true)))
        assertTrue(SlidesKeyboardBarItems.turnsOn("format.strikethrough", SlideSelectionFormat()))
    }

    @Test fun aParagraphSeparatorStartsAParagraph() {
        assertEquals(listOf(1, 1), SlidesKeyboardBarItems.paragraphs("One" + 0x2029.toChar() + "Two", 4, 0))
    }

    /** Review M1: the order "sync sent, then the revision effect for an older answer" keeps the caret the user moved. */
    @Test fun anOlderAnswerNeverMovesTheCaretTheLatestSendLeft() {
        val engine = SlidesKeyboardBarItems.EngineSelection()
        assertEquals("the first draft's selection is taken", 0 to 0, engine.take(1, 0 to 0, 0 to 0))
        engine.sent(1, 1 to 0)                                   // a typed save, caret A at 1
        // The caret moves to B; A's answer (revision 2) lands, and the paragraph sync sends B from it before the effect runs.
        engine.sent(2, 9 to 0)
        assertNull("A's answer snapped the caret back", engine.take(2, 1 to 0, 9 to 0))
        assertEquals("B's own answer is taken", 9 to 0, engine.take(3, 9 to 0, 9 to 0))
        // With nothing in flight, a newer selection the editor didn't send (a form's refresh) is taken wherever the caret is.
        assertEquals(2 to 3, engine.take(4, 2 to 3, 9 to 0))
        assertEquals(0 to 0, engine.take(5, 0 to 0, 4 to 0))
    }

    /** Review N (M1 leftover): the caret moved away from a send; once its answer is consumed, a newer engine selection applies. */
    @Test fun aNewerEngineSelectionAppliesOnceTheStaleSendsAnswerIsConsumed() {
        val engine = SlidesKeyboardBarItems.EngineSelection()
        engine.sent(1, 1 to 0)
        assertNull("the send's own answer, the caret moved since", engine.take(2, 1 to 0, 5 to 0))
        assertEquals("a newer engine selection, nothing in flight", 3 to 0, engine.take(3, 3 to 0, 5 to 0))
        assertNull("an answer no newer than what was consumed", engine.take(3, 7 to 0, 5 to 0))
    }

    @Test fun typedTextMovesWithEditsOutsideIt() {
        val typing = SlidesKeyboardBarItems.Typing(5, 8, mapOf("format.bold" to true))
        assertEquals(SlidesKeyboardBarItems.Typing(7, 10, typing.styles), typing.shifted(0, 0, 2))
        assertEquals(SlidesKeyboardBarItems.Typing(4, 7, typing.styles), typing.shifted(1, 1, 0))
        assertEquals(typing, typing.shifted(9, 0, 3))
        assertNull("an edit into it", typing.shifted(6, 1, 0))
    }

    @Test fun pendingTypingFormatsFollowTheTextTypedAtTheCaret() {
        val typing = SlidesKeyboardBarItems.Typing(5, 5, emptyMap()).with("format.bold", true)
        assertFalse(typing.typed)
        val one = typing.edited(5, 0, 1)!!
        assertEquals(6, one.end); assertTrue(one.typed)
        assertEquals("an IME replaces its composing text", 7, one.edited(5, 1, 2)!!.end)
        assertEquals("a backspace", 5, one.edited(5, 1, 0)!!.end)
        assertNull("an edit elsewhere ends it", one.edited(0, 0, 1))
        assertNull(one.edited(4, 1, 1))
        val shown = SlidesKeyboardBarItems.typing(SlidesKeyboardBarItems.Local(false, true, false, false), one, 6, 0)!!
        assertTrue(shown.bold); assertTrue(shown.italic)
        assertFalse("not at the typed end", SlidesKeyboardBarItems.typing(SlidesKeyboardBarItems.Local(false, false, false, false), one, 2, 0)!!.bold)
        assertTrue("empty text", SlidesKeyboardBarItems.typing(null, typing, 5, 0)!!.bold)
    }

    @Test fun paragraphsAreTheIndexesTheSelectionStartsAndEndsIn() {
        val text = "One\nTwo\r\nThree"
        assertEquals(listOf(0, 0), SlidesKeyboardBarItems.paragraphs(text, 1, 2))
        assertEquals(listOf(0, 1), SlidesKeyboardBarItems.paragraphs(text, 1, 4))
        assertEquals(listOf(1, 1), SlidesKeyboardBarItems.paragraphs(text, 4, 0))
        assertEquals(listOf(3, 3), SlidesKeyboardBarItems.paragraphs(text, text.length, 0))
        assertEquals("out of range is clamped", listOf(3, 3), SlidesKeyboardBarItems.paragraphs(text, 99, 5))
    }

    /**
     * Task 14: the traced race. The first save ("plaina", sent from revision 4) answers at 5 only after the second save
     * ("plainab", sent from revision 5) went out. That answer must not put "plaina" back in the view; the second's (6) is
     * adopted. A view still showing the previous draft takes a newer one (an outside change), as before.
     */
    @Test fun anEarlierSendsLateAnswerNeverPutsOlderTextInTheView() {
        assertFalse("the first send's answer, after the second went out",
            SlidesKeyboardBarItems.adoptsDraft("plainab", lastSubmitted = "plainab", lastSubmittedBase = 5, previousDraft = "plain", revision = 5))
        assertTrue("the last send's own answer",
            SlidesKeyboardBarItems.adoptsDraft("plainab", lastSubmitted = "plainab", lastSubmittedBase = 5, previousDraft = "plaina", revision = 6))
        assertTrue("an unedited view takes a newer draft",
            SlidesKeyboardBarItems.adoptsDraft("plain", lastSubmitted = "", lastSubmittedBase = -1, previousDraft = "plain", revision = 3))
        assertFalse("typing since the send keeps the view's text",
            SlidesKeyboardBarItems.adoptsDraft("plainabc", lastSubmitted = "plainab", lastSubmittedBase = 5, previousDraft = "plaina", revision = 6))
    }

    /** Task 14: formats pending over typed text still need the typing pause's save when the engine has the characters. */
    @Test fun theTypingPauseSavesFormatsPendingOverTypedText() {
        val pending = SlidesKeyboardBarItems.Typing(6, 7, mapOf("format.bold" to true, "format.italic" to true))
        assertFalse("the engine has the text, but Italic is pending over the typed b",
            SlidesKeyboardBarItems.typingSaved("plainab", "plainab", pending))
        assertTrue("nothing typed under the pending formats yet", SlidesKeyboardBarItems.typingSaved("plainab", "plainab", SlidesKeyboardBarItems.Typing(7, 7, pending.styles)))
        assertTrue("no pending formats", SlidesKeyboardBarItems.typingSaved("plainab", "plainab", null))
        assertFalse("text the engine lacks", SlidesKeyboardBarItems.typingSaved("plainabc", "plainab", null))
    }
}
