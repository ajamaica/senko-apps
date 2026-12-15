package com.usesenko.app.images

import org.junit.Assert.*
import org.junit.Test

class ImagesLayoutTest {
    private val window = ImagesLayout.Rect(0, 24, 1000, 1000)
    @Test fun widthAloneDoesNotInventHinge() { assertEquals(window, ImagesLayout.safePane(window, emptyList())) }
    @Test fun verticalOcclusionUsesLargerSafePane() {
        assertEquals(ImagesLayout.Rect(430, 24, 1000, 1000), ImagesLayout.safePane(window, listOf(ImagesLayout.Rect(400, 0, 430, 1100))))
    }
    @Test fun horizontalHingeAndImeLeaveControlsAboveFold() {
        assertEquals(ImagesLayout.Rect(0, 24, 1000, 500), ImagesLayout.safePane(window.copy(bottom = 700), listOf(ImagesLayout.Rect(0, 500, 1000, 530))))
    }
    @Test fun zeroWidthSeparatingFoldStillDividesWindow() {
        assertEquals(500, ImagesLayout.safePane(window, listOf(ImagesLayout.Rect(500, 0, 500, 1000))).width)
    }
    @Test fun outsideFoldDoesNotChangeResizedWindow() {
        assertEquals(window, ImagesLayout.safePane(window, listOf(ImagesLayout.Rect(1200, 0, 1220, 1000))))
    }
    /** Phase 4 Task 7: across a vertical hinge the editor keeps the reading-start pane, so Ask's panel takes the other one. */
    @Test fun editorKeepsTheReadingStartPane() {
        val hinge = ImagesLayout.Rect(400, 0, 430, 1100)
        assertEquals(ImagesLayout.Rect(0, 24, 400, 1000), ImagesLayout.editorPane(window, listOf(hinge), rtl = false))
        assertEquals(ImagesLayout.Rect(430, 24, 1000, 1000), ImagesLayout.editorPane(window, listOf(hinge), rtl = true))
        assertEquals(hinge, ImagesLayout.verticalHinge(window, listOf(hinge)))
        val flat = ImagesLayout.Rect(0, 500, 1000, 530)
        assertEquals("a horizontal hinge keeps the safe pane", ImagesLayout.safePane(window, listOf(flat)), ImagesLayout.editorPane(window, listOf(flat), rtl = false))
        assertEquals(null, ImagesLayout.verticalHinge(window, listOf(flat)))
        assertEquals("no hinge: the whole window", window, ImagesLayout.editorPane(window, emptyList(), rtl = true))
        assertEquals("a hinge outside the window", window, ImagesLayout.editorPane(window, listOf(ImagesLayout.Rect(1200, 0, 1220, 1000)), rtl = false))
    }
    @Test fun dimensionsAndRegistryContainOnlySupportedCommands() {
        assertEquals("""{"op":"resize","width":2048,"height":1}""", ImagesTools.resize("2048", "1"))
        listOf("0", "16385", "1.5", "NaN", "").forEach { assertTrue(runCatching { ImagesTools.resize(it, "2") }.isFailure) }
        assertTrue(ImagesTools.all.size >= 10)
        assertEquals(ImagesTools.all.size, ImagesTools.all.map { it.id }.distinct().size)
    }
}
