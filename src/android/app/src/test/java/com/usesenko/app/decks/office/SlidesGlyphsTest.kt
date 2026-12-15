package com.usesenko.app.decks.office

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** S4 critique #2, #14, #15, #18: Slides' glyphs. iOS twin: SlidesControlsTests.testTransitionsHaveTheirOwnGlyphsAndAnimateHasNoSparkle. */
class SlidesGlyphsTest {
    private val engine = listOf(
        "none", "morph", "fade", "push", "wipe", "split", "reveal", "cut", "randomBar", "shape", "uncover", "cover",
        "flash", "fallOver", "drape", "curtains", "wind", "prestige", "fracture", "crush", "peelOff", "pageCurlDouble",
        "airplane", "origami", "dissolve", "checker", "blinds", "clock", "ripple", "honeycomb", "glitter", "vortex",
        "shred", "switch", "flip", "gallery", "cube", "doors", "box", "comb", "zoom", "random", "pan", "ferris",
        "conveyor", "rotate", "window", "orbit", "flythrough",
    )

    @Test fun everyTransitionHasItsOwnGlyph() {
        val names = engine.map { SlidesGlyphs.transition(it).name }
        assertEquals("one glyph per transition", engine.size, names.toSet().size)
        assertFalse("no transition falls back to the generic arrow", SlidesGlyphs.transition("mystery").name in names)
    }

    @Test fun animateHasNoSparkle() {
        for (cls in listOf("entrance", "emphasis", "exit", "motionPath")) {
            val name = SlidesGlyphs.animationClass(cls).name
            assertFalse(name, name.contains("AutoAwesome") || name.contains("AutoFix"))
        }
    }

    /** The Slides sources name no sparkle or wand glyph, and the Select and Duplicate Slide glyphs match iOS's pointer and two squares. */
    @Test fun slidesSourcesUseTheMatchingGlyphs() {
        var dir: File? = File("").absoluteFile
        var office: File? = null
        while (dir != null && office == null) {
            File(dir, "src/main/java/com/usesenko/app/decks/office").takeIf { it.isDirectory }?.let { office = it }
            File(dir, "app/src/main/java/com/usesenko/app/decks/office").takeIf { it.isDirectory }?.let { office = it }
            dir = dir.parentFile
        }
        val decks = office!!.parentFile
        val sources = decks.walk().filter { it.extension == "kt" }.associate { it.name to it.readText() }
        for ((name, text) in sources) {
            assertFalse("$name uses a sparkle", text.contains("Icons.Outlined.AutoAwesome") || text.contains("Icons.Outlined.AutoFixHigh"))
        }
        assertTrue(sources.getValue("SlidesCanvasTools.kt").contains("SlideCanvas.Tool.SELECT -> SlidesGlyphs.Pointer"))
        assertFalse(sources.getValue("SlidesCanvasTools.kt").contains("NearMe"))
        assertTrue(sources.getValue("SlidesControls.kt").contains("Tool.DUPLICATE_SLIDE -> Icons.Outlined.LibraryAdd"))
        assertEquals("SlidesPointer", SlidesGlyphs.Pointer.name)
    }

    /** S4 critique #12, #13: the ember and surround are theme roles (Style 1.0); no Slides view spells their values out. */
    @Test fun slidesTonesAreNamedOnce() {
        var dir: File? = File("").absoluteFile
        var decks: File? = null
        while (dir != null && decks == null) {
            listOf("src/main/java/com/usesenko/app/decks", "app/src/main/java/com/usesenko/app/decks").map { File(dir, it) }.firstOrNull { it.isDirectory }?.let { decks = it }
            dir = dir.parentFile
        }
        for (file in decks!!.walk().filter { it.extension == "kt" }) {
            val code = file.readLines().filterNot { it.trimStart().startsWith("*") || it.trimStart().startsWith("//") }.joinToString("\n")
            for (raw in listOf("F0936B", "0xFFAF451F", "0xFFEDEDED", "0xFF35312A")) assertFalse("${file.name} repeats $raw", code.contains(raw, ignoreCase = true))
        }
    }
}
