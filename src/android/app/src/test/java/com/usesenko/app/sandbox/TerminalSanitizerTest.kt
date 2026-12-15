package com.usesenko.app.sandbox

import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class TerminalSanitizerTest {
    private val esc = "\u001b"
    private val bel = "\u0007"

    private fun sgr(code: String) = "$esc[${code}m"

    private fun expectClean(vararg cases: Pair<String, String>) = cases.forEach { (raw, clean) ->
        assertEquals("raw <${raw.replace(esc, "ESC")}>", clean, TerminalSanitizer.sanitize(raw))
    }

    @Test
    fun plainTextPassesThrough() {
        val multiLine = "line1\nline2\nline3"
        val tabs = "col1\tcol2\tcol3"
        expectClean("" to "", "hello world" to "hello world", multiLine to multiLine, tabs to tabs, "value is null here" to "value is null here")
    }

    @Test
    fun colourAndStyleCodesAreStripped() = expectClean(
        "${sgr("31")}ERROR${sgr("0")}: something failed" to "ERROR: something failed",
        "${sgr("1;32")}✓ pass${sgr("0")}" to "✓ pass",
        "${sgr("1")}${sgr("34")}blue bold${sgr("0")} normal ${sgr("31")}red${sgr("0")}" to "blue bold normal red",
        "${sgr("38;5;196")}red text${sgr("0")}" to "red text",
        "${sgr("33")}你好世界${sgr("0")}" to "你好世界",
        "${sgr("31")}${sgr("0")}" to "",
    )

    @Test
    fun cursorAndScreenControlsAreStripped() = expectClean(
        "$esc[2J$esc[Hhello" to "hello",
        "progress$esc[Kdone" to "progressdone",
    )

    @Test
    fun windowTitleSequencesAreStripped() = expectClean(
        "$esc]0;my-terminal${bel}some text" to "some text",
        "$esc]0;title$esc\\content" to "content",
    )

    @Test
    fun charsetSelectionIsStrippedButUnknownFinalCharIsKept() = expectClean(
        "$esc(Bhello$esc)0" to "hello",
        "$esc(Zhello" to "(Zhello",
    )

    @Test
    fun carriageReturnOverwritesFromColumnZero() = expectClean(
        "AAAA\rBB" to "BBAA",
        "10%\r50%\r100%" to "100%",
        "\rHello" to "Hello",
        "line1\rLINE\nline2" to "LINE1\nline2",
        "\r" to "",
    )

    @Test
    fun crlfEndsALine() = expectClean("line1\r\nline2\r\nline3" to "line1\nline2\nline3")

    @Test
    fun escapesTakeNoColumnsWhenOverwriting() = expectClean(
        "${sgr("32")}downloading${sgr("0")}\r${sgr("32")}complete   ${sgr("0")}" to "complete",
        "  50%[=====>    ]\r 100%[=========>]" to "100%[=========>]",
    )

    @Test
    fun nullArtifactsAreRemoved() = expectClean("file:nullnullnull\nnull\nok" to "file:\nok")

    @Test
    fun shortOutputIsReturnedAsIs() {
        listOf("short" to 100, "a".repeat(100) to 100).forEach { (text, limit) ->
            assertSame(text, TerminalSanitizer.truncateIfNeeded(text, limit))
        }
        val underDefault = "a".repeat(49_999)
        assertSame(underDefault, TerminalSanitizer.truncateIfNeeded(underDefault))
    }

    @Test
    fun longOutputKeepsHeadAndTail() {
        val text = "A".repeat(50) + "B".repeat(50) + "C".repeat(50)
        val cut = TerminalSanitizer.truncateIfNeeded(text, 100)
        assertTrue(cut.startsWith("A".repeat(50)))
        assertTrue(cut.endsWith("C".repeat(50)))
        assertTrue(cut, cut.contains("[... 50 characters omitted ...]"))
        assertTrue(TerminalSanitizer.truncateIfNeeded("x".repeat(200), 100).contains("[... 100 characters omitted ...]"))
    }

    @Test
    fun defaultLimitIsFiftyThousand() {
        val cut = TerminalSanitizer.truncateIfNeeded("x".repeat(60_000))
        assertTrue(cut.contains("[... 10000 characters omitted ...]"))
        assertTrue(cut.length < 60_000)
    }
}
