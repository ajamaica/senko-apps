package com.usesenko.app.ui.preview

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PreviewShortcutRulesTest {
    @Test fun resourcePathDropsTheAppRoot() {
        assertEquals("/workspace/a.html", PreviewShortcutRules.resourcePath("/var/senko/workspace/a.html"))
    }

    @Test fun resourcePathMapsTheOldRootFirst() {
        assertEquals("/workspace/a.html", PreviewShortcutRules.resourcePath("/var/minis/workspace/a.html"))
    }

    @Test fun resourcePathAlwaysStartsWithASlash() {
        assertEquals("/a.html", PreviewShortcutRules.resourcePath("a.html"))
        assertEquals("/", PreviewShortcutRules.resourcePath("/var/senko"))
        assertEquals("/tmp/a.html", PreviewShortcutRules.resourcePath("/tmp/a.html"))
    }

    @Test fun shortcutIdIsTheUnsignedHexOfTheStringHash() {
        // Literal values: a change here orphans every shortcut already pinned.
        assertEquals("html_preview_db5baa29", PreviewShortcutRules.shortcutId("s1", "/a.html"))
        assertEquals("html_preview_bf149ada", PreviewShortcutRules.shortcutId("session", "/workspace/index.html"))
        assertEquals("html_preview_63872600", PreviewShortcutRules.shortcutId("abc", "/workspace/game.html"))
        assertEquals("html_preview_0", PreviewShortcutRules.shortcutId("", ""))
    }

    @Test fun linkPathJoinsSessionAndResource() {
        assertEquals("/abc/workspace/a.html", PreviewShortcutRules.linkPath("abc", "/workspace/a.html"))
    }

    @Test fun labelPrefersTheTitle() {
        assertEquals("My page", PreviewShortcutRules.label("My page", "/a/b.html", "Mini app"))
    }

    @Test fun blankTitleUsesTheFileStem() {
        assertEquals("report.final", PreviewShortcutRules.label("  ", "/a/report.final.html", "Mini app"))
        assertEquals("noextension", PreviewShortcutRules.label("", "/a/noextension", "Mini app"))
    }

    @Test fun blankStemUsesTheFallback() {
        assertEquals("Mini app", PreviewShortcutRules.label("", "/a/.html", "Mini app"))
        assertEquals("Mini app", PreviewShortcutRules.label("", "/", "Mini app"))
    }

    @Test fun shortTextIsUntouched() {
        assertEquals("short", PreviewShortcutRules.truncated("short", 20))
        assertEquals("a".repeat(20), PreviewShortcutRules.truncated("a".repeat(20), 20))
    }

    @Test fun longTextCutsAtTheLimit() {
        assertEquals("a".repeat(20), PreviewShortcutRules.truncated("a".repeat(30), 20))
    }

    @Test fun truncationNeverSplitsASurrogatePair() {
        val cut = PreviewShortcutRules.truncated("a".repeat(19) + "😀" + "b", 20)
        assertEquals("a".repeat(19), cut)
    }

    @Test fun truncationKeepsACombiningMarkWithItsLetter() {
        assertEquals("a".repeat(19), PreviewShortcutRules.truncated("a".repeat(19) + "é" + "b", 20))
    }

    @Test fun aSingleGraphemeOverTheLimitStaysWhole() {
        val emoji = "😀"
        assertEquals(emoji, PreviewShortcutRules.truncated(emoji + "abc", 1))
    }

    @Test fun lettersUppercase() {
        assertEquals(PreviewShortcutRules.Monogram("Q", false), PreviewShortcutRules.monogram("quiz"))
        assertEquals(PreviewShortcutRules.Monogram("猫", false), PreviewShortcutRules.monogram("猫咪"))
    }

    @Test fun anExpandingUppercaseStaysOneGlyph() {
        assertEquals("S", PreviewShortcutRules.monogram("ßeta").glyph)
    }

    @Test fun emojiStaysAsItIs() {
        assertEquals(PreviewShortcutRules.Monogram("😀", true), PreviewShortcutRules.monogram("😀 party"))
    }

    @Test fun blankLabelsDrawTheFallbackLetter() {
        val fallback = PreviewShortcutRules.Monogram("S", false)
        for (label in listOf("", "   ", "​", "‍️", "\u0000\t")) {
            assertEquals(fallback, PreviewShortcutRules.monogram(label))
        }
    }

    @Test fun leadingInvisiblesAreSkipped() {
        assertEquals("A", PreviewShortcutRules.monogram("​  apple").glyph)
    }

    @Test fun colourIsStableAndCoversEvenTheLowestHash() {
        assertEquals(PreviewShortcutRules.monogramColor("seed"), PreviewShortcutRules.monogramColor("seed"))
        val lowest = "polygenelubricants"
        assertEquals(Int.MIN_VALUE, lowest.hashCode())
        assertTrue(PreviewShortcutRules.monogramColor(lowest) in PreviewShortcutRules.monogramColors)
    }

    @Test fun paletteHasSixTonesReadableUnderWhite() {
        assertTrue(PreviewShortcutRules.monogramColors.toSet().size >= 6)
        PreviewShortcutRules.monogramColors.forEach { color ->
            val ratio = 1.05 / (luminance(color) + 0.05)
            assertTrue("${Integer.toHexString(color)} is $ratio:1", ratio >= 4.5)
        }
    }

    private fun luminance(argb: Int): Double {
        fun channel(shift: Int): Double {
            val value = (argb shr shift and 0xFF) / 255.0
            return if (value <= 0.03928) value / 12.92 else Math.pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }
}
