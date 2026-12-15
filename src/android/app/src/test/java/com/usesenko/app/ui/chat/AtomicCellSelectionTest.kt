package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.text.SelectionRules
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A long-press in a table cell selects the whole cell; prose selects a clause. */
class AtomicCellSelectionTest {

    private fun cell(text: String): String? = SelectionRules.wholeCell(text)?.let { (a, b) -> text.substring(a, b) }

    private fun clause(text: String, offset: Int): String =
        SelectionRules.clauseAt(text, offset).let { (a, b) -> text.substring(a, b) }

    @Test
    fun `a number with a thousands comma is selected whole as a cell`() {
        assertEquals("1,200", cell("1,200"))
    }

    @Test
    fun `the clause rule would cut the same number at its comma`() {
        assertEquals("1,", clause("1,200", 0))
    }

    @Test
    fun `cells holding punctuation, names or CJK text come back whole`() {
        for (text in listOf("v1.2 beta", "Alice Smith", "张三，项目经理", "alpha, beta, gamma")) {
            assertEquals(text, cell(text))
        }
    }

    @Test
    fun `surrounding whitespace is left out of a cell`() {
        assertEquals("spaced value", cell("  spaced value  "))
    }

    @Test
    fun `an empty or blank cell selects nothing`() {
        assertNull(SelectionRules.wholeCell(""))
        assertNull(SelectionRules.wholeCell("   "))
    }

    @Test
    fun `a clause without stops spans the whole text`() {
        assertEquals("Alice Smith", clause("Alice Smith", 3))
    }

    @Test
    fun `a clause ends at and includes the next sentence stop`() {
        assertEquals("Hello world.", clause("Hello world. Second sentence here.", 2))
    }
}
