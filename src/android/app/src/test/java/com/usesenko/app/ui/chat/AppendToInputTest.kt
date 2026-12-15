package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Adding a quoted snippet to the composer draft ("Append to input"). */
class AppendToInputTest {

    private fun join(draft: String, snippet: String) = ChatViewModel.joinDraftWithSnippet(draft, snippet)

    @Test
    fun `a draft ending in a line break gets the snippet without an extra space`() {
        assertEquals("First paragraph.\nquoted ", join("First paragraph.\n", "quoted"))
        assertEquals("Intro.\n\nquoted ", join("Intro.\n\n", "quoted"))
        assertEquals("hello\nworld ", join("hello\n", "world"))
    }

    @Test
    fun `a draft ending in a space is not given a second one`() {
        assertEquals("hello world ", join("hello ", "world"))
    }

    @Test
    fun `a draft ending in a letter is separated from the snippet by one space`() {
        assertEquals("hello world ", join("hello", "world"))
    }

    @Test
    fun `an empty or blank draft is replaced by the snippet and a space`() {
        assertEquals("snippet ", join("", "snippet"))
        assertEquals("snippet ", join("   \n  ", "snippet"))
    }

    @Test
    fun `a blank snippet appends nothing`() {
        for (snippet in listOf("   ", "", "\n\t ")) {
            assertNull("snippet <$snippet>", join("my draft", snippet))
        }
    }

    @Test
    fun `the snippet is trimmed at both ends but keeps inner line breaks`() {
        assertEquals("draft snippet ", join("draft", "  snippet  "))
        assertEquals("draft line1\nline2 ", join("draft", "  line1\nline2  "))
    }

    @Test
    fun `the draft itself is kept character for character`() {
        val draft = "  leading spaces and\ttabs\nkept  "
        val result = join(draft, "snippet")!!
        assertEquals(draft, result.substring(0, draft.length))
    }

    @Test
    fun `repeated appends build a space-separated run`() {
        val result = listOf("alpha", "beta", "gamma").fold("") { draft, word -> join(draft, word)!! }
        assertEquals("alpha beta gamma ", result)
    }
}
