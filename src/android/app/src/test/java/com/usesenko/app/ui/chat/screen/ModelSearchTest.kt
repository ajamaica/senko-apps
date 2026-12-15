package com.usesenko.app.ui.chat.screen

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ModelSearchTest {

    @Test
    fun `an empty query matches everything`() {
        assertTrue(ModelSearch.matches("Claude", ""))
        assertTrue(ModelSearch.matches("", ""))
    }

    @Test
    fun `a substring matches in any case`() {
        assertTrue(ModelSearch.matches("Claude Opus", "opus"))
        assertTrue(ModelSearch.matches("claude opus", "OPUS"))
    }

    @Test
    fun `characters in order match across gaps, in any case`() {
        assertTrue(ModelSearch.matches("gpt-4o-mini", "G4M"))
        assertTrue(ModelSearch.matches("Claude Opus", "clop"))
    }

    @Test
    fun `characters out of order do not match`() {
        assertFalse(ModelSearch.matches("gpt-4o", "o4"))
    }

    @Test
    fun `a query longer than the text does not match`() {
        assertFalse(ModelSearch.matches("gp", "gpt"))
        assertFalse(ModelSearch.matches("", "g"))
    }

    @Test
    fun `a repeated character needs a second occurrence`() {
        assertFalse(ModelSearch.matches("abc", "aa"))
        assertTrue(ModelSearch.matches("aba", "aa"))
    }
}
