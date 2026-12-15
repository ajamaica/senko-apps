package com.usesenko.app.sandbox

import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Smoke checks that terminal cleaning behaves the same on the Android runtime as on the JVM. */
@RunWith(AndroidJUnit4::class)
class TerminalSanitizerInstrumentedTest {
    private val esc = "\u001b"
    private fun green(text: String) = "$esc[32m$text$esc[0m"

    @Test
    fun packageInstallLogLosesItsColours() {
        val lines = listOf("(1/3) Installing busybox", "(2/3) Installing musl", "(3/3) Installing alpine-base")
        assertEquals(lines.joinToString("\n"), TerminalSanitizer.sanitize(lines.joinToString("\n", transform = ::green)))
    }

    @Test
    fun progressBarKeepsOnlyItsLastState() {
        val clean = TerminalSanitizer.sanitize("Downloading...\r  50% [======>       ]\r 100% [=============]")
        assertTrue(clean, clean.contains("100%"))
        assertFalse(clean, clean.contains("50%"))
    }

    @Test
    fun buildOutputWithCursorMovesKeepsItsText() {
        val raw = "$esc[1;34m==>$esc[0m $esc[1mBuilding project...$esc[0m\n$esc[K$esc[2A$esc[1G${green("✓")} Done"
        val clean = TerminalSanitizer.sanitize(raw)
        listOf("==>", "Building project...", "Done").forEach { assertTrue("missing $it in $clean", clean.contains(it)) }
    }

    @Test
    fun hugeOutputIsTruncated() {
        val cut = TerminalSanitizer.truncateIfNeeded("x".repeat(100_000))
        assertTrue(cut.length < 100_000)
        assertTrue(cut.contains("characters omitted"))
    }

    @Test
    fun cjkTextSurvives() {
        assertEquals("日本語テスト and 中文测试", TerminalSanitizer.sanitize("$esc[33m日本語テスト$esc[0m and $esc[31m中文测试$esc[0m"))
    }
}
