package com.usesenko.app.code.core

import com.usesenko.app.code.ui.CodeHoverShown
import com.usesenko.app.code.ui.signatureParts
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Phase 5 Android-B: everything a server sends is shown inert and capped (CodeUntrustedText): bidi overrides and control
 * characters as visible escapes, right-to-left runs set apart, a Markdown link, HTML and fences as plain text, a 1 MiB
 * message cut to the engine's 4 KiB, hover parts to 64 KiB in all, escaping linear. iOS twins:
 * CodeDiagnosticsTests.testHostileServerTextIsShownInertAndCapped, testHoverTextIsPlainAndNothingActs,
 * testServerTextKeepsRightToLeftRunsApartAndPathsShowHiddenCharacters.
 */
class CodeUntrustedTextTest {
    @Test fun hostileServerTextIsShownInertAndCapped() {
        // A bidi override that would reverse "evil" on screen, and a zero-width space: both shown as escapes.
        val bidi = CodeUntrustedText.shown("abc‮evil​x", CodeUntrustedText.DIAGNOSTIC_BYTES)
        assertEquals("abc\\u{202E}evil\\u{200B}x", bidi)
        assertFalse(bidi.contains('‮'))
        // A Markdown link and HTML stay their characters: the text has nothing that acts, and the Text shows it plain.
        val link = "[click](javascript:alert(1)) <img src=x onerror=alert(1)> <b>bold</b> **x**"
        assertEquals(link, CodeUntrustedText.shown(link, CodeUntrustedText.DIAGNOSTIC_BYTES))
        // Line breaks stay breaks, tabs four spaces, a lone carriage return an escape, controls escapes.
        assertEquals("a\nb    c\\r\\u{0007}", CodeUntrustedText.shown("a\r\nb\tc\r\u0007", CodeUntrustedText.ITEM_BYTES))
        // 1 MiB of message: cut to the engine's 4 KiB with the marker, at once.
        val huge = "x".repeat(1 shl 20)
        val started = System.nanoTime()
        val shown = CodeUntrustedText.shown(huge, CodeUntrustedText.DIAGNOSTIC_BYTES)
        assertEquals(CodeUntrustedText.DIAGNOSTIC_BYTES + 1, shown.length)
        assertTrue(shown.endsWith(CodeUntrustedText.CUT_MARKER))
        assertTrue("cut at once (${(System.nanoTime() - started) / 1_000_000} ms)", System.nanoTime() - started < 500_000_000)
        // Cut on a character boundary: a 4-byte character that doesn't fit is left out whole.
        val emoji = "a".repeat(1_022) + "😀"
        assertEquals("a".repeat(1_022) + CodeUntrustedText.CUT_MARKER, CodeUntrustedText.shown(emoji, CodeUntrustedText.ITEM_BYTES))
        // The marker the editor draws for a break, sent by the server, is an escape, never a marker.
        assertEquals("\\u{21B5}", CodeUntrustedText.shown("↵", CodeUntrustedText.ITEM_BYTES))
    }

    @Test fun serverTextKeepsRightToLeftRunsApart() {
        val shown = CodeUntrustedText.shown("x = 1 > שלום < 2", CodeUntrustedText.ITEM_BYTES)
        assertEquals("x = 1 > ‎שלום‎ < 2", shown)
    }

    @Test fun hoverTextIsPlainAndNothingActs() {
        val hover = CodeHover.of(codeJson.parseToJsonElement(
            """{"parts":[{"text":"See [the docs](https://example.com) <img src=x onerror=alert(1)>"},{"code":"def f() -> None","language":"python"},{"text":"‮"}]}"""))!!
        val rows = CodeHoverShown.rows(hover)
        assertEquals(3, rows.size)
        assertEquals("See [the docs](https://example.com) <img src=x onerror=alert(1)>", rows[0].text)
        assertFalse(rows[0].code)
        assertEquals("def f() -> None", rows[1].text)
        assertTrue(rows[1].code)
        assertEquals("\\u{202E}", rows[2].text)
        // 64 KiB in all, across the parts.
        val big = CodeHover(List(4) { CodeHover.Part.Text("y".repeat(40_000)) })
        val capped = CodeHoverShown.rows(big)
        assertTrue(capped.sumOf { it.text.length } <= CodeUntrustedText.HOVER_BYTES + 4)
        // Linear: 64 KiB where every other character is hidden escapes in well under a second on the JVM.
        val hostile = CodeHover(listOf(CodeHover.Part.Text("a​".repeat(32_768))))
        val started = System.nanoTime()
        CodeHoverShown.rows(hostile)
        assertTrue("linear (${(System.nanoTime() - started) / 1_000_000} ms)", System.nanoTime() - started < 1_000_000_000)
        // Nothing of the server's text in toString (logs, exception messages).
        assertFalse(hover.toString().contains("docs"))
        assertFalse(rows.toString().contains("docs"))
    }

    @Test fun signatureBannerBoldsActiveParameter() {
        val (before, bold, after) = signatureParts("f(value, sep)", CodeSignatureHelp.Parameter("sep", 9, 12))
        assertEquals("f(value, ", before)
        assertEquals("sep", bold)
        assertEquals(")", after)
        // Offsets past the label are clamped; no offsets: nothing bold.
        assertEquals(Triple("f(a)", "", ""), signatureParts("f(a)", CodeSignatureHelp.Parameter("a")))
        assertEquals("a)", signatureParts("f(a)", CodeSignatureHelp.Parameter("a", 2, 99)).second)
        // A bidi override in the label is an escape in the banner.
        assertEquals("\\u{202E}", signatureParts("‮", null).first)
    }
}
