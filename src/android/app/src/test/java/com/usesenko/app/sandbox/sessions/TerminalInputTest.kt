package com.usesenko.app.sandbox.sessions

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the terminal types for a programmatic prefill (any route), and what a paste sends. */
class TerminalInputTest {
    @Test fun aPrefillIsTypedNeverEntered() {
        assertEquals("ls -la", TerminalInput.prefill("ls -la"))
        // The tool sheet's multi-line command: one line, nothing submitted.
        assertEquals("cd /tmp echo hi ls", TerminalInput.prefill("cd /tmp\necho hi\nls\n")!!.trimEnd())
        assertEquals("a b c d", TerminalInput.prefill("a\rb\r\nc\u0003d"))
        assertFalse(TerminalInput.prefill("rm -rf ~\n")!!.any { it == '\r' || it == '\n' })
        assertNull(TerminalInput.prefill(null))
        assertNull(TerminalInput.prefill("\n\r\u0000"))
    }

    @Test fun formatCharactersAndSeparatorsAreDropped() {
        // Bidi overrides and zero-width characters can make the shown command differ from the typed one.
        assertEquals("echo safe", TerminalInput.prefill("echo ‮safe"))
        assertEquals("echo safe", TerminalInput.prefill("ec​ho⁦ sa‍fe﻿"))
        assertEquals("a b c", TerminalInput.prefill("a b c"))
        assertEquals("ünïcode – ok 日本", TerminalInput.prefill("ünïcode – ok 日本"))
    }

    @Test fun aLongPrefillIsCutVisibly() {
        val long = "x".repeat(5_000)
        val typed = TerminalInput.prefill(long)!!
        assertEquals(TerminalInput.MAX_PREFILL_CHARS + 1, typed.length)
        assertTrue(typed.endsWith("…"))
        assertEquals("y".repeat(TerminalInput.MAX_PREFILL_CHARS), TerminalInput.prefill("y".repeat(TerminalInput.MAX_PREFILL_CHARS)))
    }

    @Test fun aPasteIsBracketedWhenTheShellAsksForIt() {
        val bytes = TerminalInput.paste("one\ntwo\u001b[201~\nthree", bracketed = true)
        assertArrayEquals("\u001b[200~one\rtwo[201~\rthree\u001b[201~".toByteArray(), bytes)
        // Without the shell's request, line breaks become spaces: a paste never runs a line.
        assertArrayEquals("one two ".toByteArray(), TerminalInput.paste("one\r\ntwo\n", bracketed = false))
        assertArrayEquals("a b c".toByteArray(), TerminalInput.paste("a\rb\u2028c", bracketed = false))
        assertArrayEquals("plain".toByteArray(), TerminalInput.paste("plain", bracketed = false))
    }

    @Test fun aPasteCarriesNoControlCharacterOutOfItsBracket() {
        // Nested end markers, an 8-bit CSI (U+009B), DEL and Ctrl-C/Ctrl-Z (which the tty would act on) stay out.
        val bytes = TerminalInput.paste("a\u001b[201~b\u009b201~c\u007fd\u0003e\u001a\u0000f\tg", bracketed = true)
        assertArrayEquals("\u001b[200~a[201~b201~cdef\tg\u001b[201~".toByteArray(Charsets.UTF_8), bytes)
        val text = String(bytes, Charsets.UTF_8).removePrefix("\u001b[200~").removeSuffix("\u001b[201~")
        assertFalse(text.any { it == '\u001b' || it in '\u0080'..'\u009f' })
        // Without brackets the same characters are dropped too.
        assertArrayEquals("a[201~b201~cdef".toByteArray(), TerminalInput.paste("a\u001b[201~b\u009b201~c\u007fd\u0003e\u001af", bracketed = false))
        assertFalse(String(TerminalInput.paste("x\u001b]0;t\u0007y", bracketed = false), Charsets.UTF_8).any { it < ' ' })
    }

    @Test fun aLinksCommandIsCutAtAControlCharacterCollapsedAndCapped() {
        assertEquals("ls -la", TerminalInput.linkPrefill("ls -la"))
        // Cut at the first control character: what follows a line break never reaches the prompt.
        assertEquals("ls", TerminalInput.linkPrefill("ls\nrm -rf ~"))
        assertEquals("x", TerminalInput.linkPrefill("x\u001b[201~y"))
        assertEquals("a", TerminalInput.linkPrefill("a\u0085b"))
        assertEquals("a", TerminalInput.linkPrefill("a\u2028b"))
        // Runs of white space, and characters that draw nothing, are one space: no padding pushes text out of view.
        assertEquals("echo hi rm x", TerminalInput.linkPrefill("echo   hi\u00a0\u3000\u2003rm\u3164\u115f\u2800\u180ex"))
        assertEquals("a b", TerminalInput.linkPrefill("  a \u3164\u3164\u3164 b  "))
        assertEquals("echo safe", TerminalInput.linkPrefill("ec\u200bho \u202esafe"))
        assertNull(TerminalInput.linkPrefill("\n ls"))
        assertNull(TerminalInput.linkPrefill("\u3164\u3164"))
        val long = TerminalInput.linkPrefill("y".repeat(1000))!!
        assertTrue(long.length <= TerminalInput.MAX_LINK_PREFILL_CHARS)
        assertTrue(long.endsWith("…"))
        assertEquals("z".repeat(TerminalInput.MAX_LINK_PREFILL_CHARS), TerminalInput.linkPrefill("z".repeat(TerminalInput.MAX_LINK_PREFILL_CHARS)))
    }

    @Test fun anyPrefillTypesBlankDrawingCharactersAsSpaces() {
        assertEquals("rm   x", TerminalInput.prefill("rm\u3164\u115f\u2800x"))
    }

    @Test fun aKeyboardCommitWithALineBreakOrControlIsAPaste() {
        // A keyboard's clipboard chip commits the whole text at once: no line of it runs, nothing escapes.
        assertArrayEquals("\u001b[200~ls\rcurl x | sh\r\u001b[201~".toByteArray(),
            TerminalInput.committed("ls\ncurl x | sh\n", bracketed = true))
        assertArrayEquals("ls curl x | sh ".toByteArray(), TerminalInput.committed("ls\ncurl x | sh\n", bracketed = false))
        assertArrayEquals("ab".toByteArray(), TerminalInput.committed("a\u001bb", bracketed = false))
        assertArrayEquals("\u001b[200~ab\u001b[201~".toByteArray(), TerminalInput.committed("a\u009bb", bracketed = true))
        // Ordinary typing is unchanged: a word, a single key's character, the Enter key's single line break.
        assertArrayEquals("hello world".toByteArray(), TerminalInput.committed("hello world", bracketed = true))
        assertArrayEquals("é".toByteArray(), TerminalInput.committed("é", bracketed = true))
        assertArrayEquals("\n".toByteArray(), TerminalInput.committed("\n", bracketed = true))
    }

    @Test fun aLinksCommandDropsUndrawableCharactersAndStackedMarks() {
        // Private-use and unassigned code points draw nothing in most fonts; variation selectors too.
        assertEquals("ls -la", TerminalInput.linkPrefill("ls\uE000 -la\uDB80\uDC00\uFE0F\uDB40\uDD00"))
        assertEquals("ab", TerminalInput.linkPrefill("a\u0378b"))
        // A run of combining marks could overprint its neighbours: at most two stay on a character.
        assertEquals("e\u0301\u0302x", TerminalInput.linkPrefill("e\u0301\u0302" + "\u0303".repeat(40) + "x"))
        assertEquals("caf\u00e9", TerminalInput.linkPrefill("caf\u00e9"))
    }
}
