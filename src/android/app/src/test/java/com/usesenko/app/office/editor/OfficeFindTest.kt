package com.usesenko.app.office.editor

import org.junit.Assert.assertEquals
import org.junit.Test

/** Find in the editor: case-insensitive, non-overlapping matches, and the next / previous match from the caret. */
class OfficeFindTest {
    @Test fun matchesIgnoreCaseAndKeepTheQueryLength() {
        assertEquals(listOf(0..6, 22..28), OfficeFind.matches("Details\n[Add the more details.]\n", "details"))
        assertEquals(listOf(3..5), OfficeFind.matches("Straße STR", "AßE"))
    }

    @Test fun matchesDoNotOverlap() {
        assertEquals(listOf(0..1, 2..3), OfficeFind.matches("aaaaa", "aa"))
    }

    @Test fun anEmptyQueryOrNoHitFindsNothing() {
        assertEquals(emptyList<IntRange>(), OfficeFind.matches("anything", ""))
        assertEquals(emptyList<IntRange>(), OfficeFind.matches("anything", "zzz"))
    }

    private val three = listOf(2..4, 10..12, 20..22)

    @Test fun atOrAfterTakesTheMatchAtTheCaretAndWrapsToTheFirst() {
        assertEquals(0, OfficeFind.atOrAfter(three, 0))
        assertEquals(1, OfficeFind.atOrAfter(three, 10))
        assertEquals(2, OfficeFind.atOrAfter(three, 11))
        assertEquals(0, OfficeFind.atOrAfter(three, 21))
    }

    @Test fun afterSkipsTheMatchAtTheCaretAndWrapsAtTheEnd() {
        assertEquals(1, OfficeFind.after(three, 2))
        // A caret inside a match goes on to the next one.
        assertEquals(1, OfficeFind.after(three, 3))
        assertEquals(0, OfficeFind.after(three, 20))
        assertEquals(0, OfficeFind.after(three, 99))
    }

    @Test fun beforeTakesTheMatchStartingBeforeTheCaretAndWrapsAtTheStart() {
        assertEquals(0, OfficeFind.before(three, 10))
        // A caret inside a match goes back to that match's start.
        assertEquals(1, OfficeFind.before(three, 11))
        assertEquals(2, OfficeFind.before(three, 2))
        assertEquals(2, OfficeFind.before(three, 0))
    }

    @Test fun replaceSkipsMatchesOverParagraphMarksAndObjects() {
        val text = "ab\ncd\uFFFCab\n"
        // "b\nc" crosses a mark, "d\uFFFC" an object, and out-of-range or overlapping ones go too.
        assertEquals(listOf(0..1, 6..7),
            OfficeFind.replaceable(text, listOf(6..7, 1..3, 4..5, 0..1, 1..1, 7..20)))
        assertEquals(emptyList<IntRange>(), OfficeFind.replaceable(text, listOf(2..2, 5..5)))
    }

    @Test fun replacedRangesShiftByTheEarlierReplacements() {
        assertEquals(listOf(0..4, 7..11), OfficeFind.replaced(listOf(0..2, 5..7), "hello"))
        assertEquals(listOf(0..0, 3..3), OfficeFind.replaced(listOf(0..2, 5..7), "x"))
        // An empty replacement is an empty range where the match was.
        assertEquals(listOf(0 until 0, 2 until 2), OfficeFind.replaced(listOf(0..2, 5..7), ""))
    }

    @Test fun aReplacementHasNoParagraphMarksOrObjects() {
        assertEquals("abc", OfficeFind.replacementText("a\nb\r\uFFFCc"))
    }
}
