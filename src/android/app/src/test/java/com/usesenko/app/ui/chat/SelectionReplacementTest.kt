package com.usesenko.app.ui.chat

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.ui.chat.core.SelectionEdit
import com.usesenko.app.ui.chat.core.SelectionEdit.Replacement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Selecting a span in the composer and typing over it is how dictation corrections are learned. */
class SelectionReplacementTest {

    private fun replaced(previous: String, start: Int, end: Int, next: String): Replacement? {
        val before = TextFieldValue(previous, TextRange(start, end))
        return SelectionEdit.replacement(before.text, before.selection.start, before.selection.end, next)
    }

    @Test
    fun `typing over a selected word is a replacement`() {
        assertEquals(Replacement("石塘", "食堂"), replaced("我们约在石塘见面", 4, 6, "我们约在食堂见面"))
    }

    @Test
    fun `the selection may sit at either end of the text`() {
        assertEquals(Replacement("石塘", "食堂"), replaced("石塘在哪", 0, 2, "食堂在哪"))
        assertEquals(Replacement("石塘", "食堂"), replaced("我们去石塘", 3, 5, "我们去食堂"))
    }

    @Test
    fun `a backwards selection counts the same`() {
        assertEquals(Replacement("石塘", "食堂"), replaced("我们约在石塘见面", 6, 4, "我们约在食堂见面"))
    }

    @Test
    fun `typing at a caret is not a replacement`() {
        assertNull(replaced("我们约在", 4, 4, "我们约在食"))
    }

    @Test
    fun `deleting the selection is not a replacement`() {
        assertNull(replaced("我们约在石塘见面", 4, 6, "我们约在见面"))
        assertNull(replaced("石塘", 0, 2, ""))
    }

    @Test
    fun `an unchanged text is not a replacement`() {
        assertNull(replaced("我们约在石塘见面", 4, 6, "我们约在石塘见面"))
    }

    @Test
    fun `replacing only whitespace is not a replacement`() {
        assertNull(replaced("甲   乙", 1, 4, "甲乙丙"))
    }

    @Test
    fun `a change outside the selection is not a replacement`() {
        assertNull(replaced("我们约在石塘见面", 4, 6, "他们约在食堂见面"))
    }

    @Test
    fun `a selection past the end is clamped by the text field first`() {
        assertEquals(Replacement("短", "长"), replaced("短", 0, 5, "长"))
    }

    @Test
    fun `an out-of-range selection given directly is refused`() {
        assertNull(SelectionEdit.replacement("短", 0, 5, "长"))
    }
}
