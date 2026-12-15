package com.usesenko.app.office.core

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The editor's layout rules (plan rulings 6, 7 and 9; SPEC "Accessibility" 3), pinned by
 * layout/cases.json. iOS mirror: OfficeLayoutTests.swift.
 */
class OfficeLayoutTest {
    @Suppress("UNCHECKED_CAST")
    private fun root() = OfficeFixtures.json("layout/cases.json") as Map<String, Any?>

    @Suppress("UNCHECKED_CAST")
    @Test fun chromeCases() {
        val cases = root()["chrome"] as List<Map<String, Any?>>
        assertEquals(14, cases.size)
        for (c in cases) {
            val i = c["input"] as Map<String, Any?>
            val e = c["expected"] as Map<String, Any?>
            val name = c["name"] as String
            val chrome = OfficeLayout.chrome(
                OfficeLayout.Input(
                    width = (i["width"] as Number).toDouble(), height = (i["height"] as Number).toDouble(), keyboard = (i["keyboard"] as Number).toDouble(),
                    textWidthTwips = i["textWidthTwips"] as Int, editingCell = i["editingCell"] as Boolean,
                    formatOpen = i["formatOpen"] as Boolean, saveError = i["saveError"] as Boolean,
                ),
            )
            assertEquals(name, (e["pageColumnWidth"] as Number).toDouble(), chrome.pageColumnWidth, 0.001)
            assertEquals(name, e["formatAsSidePanel"], chrome.formatAsSidePanel)
            assertEquals(name, e["showsTitleRow"], chrome.showsTitleRow)
            assertEquals(name, e["cellBar"], chrome.cellBar.value)
        }
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun resizeCases() {
        val cases = root()["resize"] as List<Map<String, Any?>>
        assertEquals(6, cases.size)
        for (c in cases) {
            val drawn = (c["drawn"] as Number).toDouble()
            val larger = c["larger"] as Boolean
            val column = (c["column"] as Number).toDouble()
            assertEquals("$drawn $larger $column", (c["expected"] as Number).toDouble(), OfficeLayout.resizeStep(drawn, larger, column), 0.001)
        }
    }

    @Test fun thePageColumnFollowsTheTextWidth() {
        assertEquals(671.8, OfficeLayout.pageColumnWidth(2000.0, 9360), 0.001)
        assertEquals(914.8, OfficeLayout.pageColumnWidth(2000.0, 12960), 0.001)
        assertEquals("never wider than the room", 300.0, OfficeLayout.pageColumnWidth(300.0, 9360), 0.001)
        assertEquals("the minimum", 320.0, OfficeLayout.pageColumnWidth(2000.0, 720), 0.001)
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun pageCases() {
        val cases = root()["page"] as List<Map<String, Any?>>
        assertEquals(20, cases.size)
        for (c in cases) {
            val i = c["input"] as Map<String, Any?>
            val e = c["expected"] as Map<String, Any?>
            val p = i["page"] as Map<String, Any?>
            val name = c["name"] as String
            val chrome = OfficeLayout.chrome(
                OfficeLayout.Input(
                    width = (i["width"] as Number).toDouble(), height = (i["height"] as Number).toDouble(), keyboard = (i["keyboard"] as Number).toDouble(),
                    textWidthTwips = i["textWidthTwips"] as Int, editingCell = i["editingCell"] as Boolean,
                    formatOpen = i["formatOpen"] as Boolean, saveError = i["saveError"] as Boolean,
                    wideClass = i["wideClass"] as Boolean,
                    page = OfficeLayout.Page((p["width"] as Number).toLong(), (p["left"] as Number).toLong(), (p["right"] as Number).toLong()),
                    hardwareKeyboard = i["hardwareKeyboard"] as Boolean,
                ),
            )
            assertEquals(name, e["mode"], chrome.mode.value)
            assertEquals(name, (e["pageColumnWidth"] as Number).toDouble(), chrome.pageColumnWidth, 0.001)
            assertEquals(name, e["formatAsSidePanel"], chrome.formatAsSidePanel)
            assertEquals(name, e["showsTitleRow"], chrome.showsTitleRow)
            assertEquals(name, e["cellBar"], chrome.cellBar.value)
            assertEquals(name, e["showsKeyboardBar"], chrome.showsKeyboardBar)
            val expected = e["page"] as Map<String, Any?>?
            if (expected == null) {
                assertNull(name, chrome.page)
            } else {
                val frame = chrome.page
                assertNotNull("$name: no page frame", frame)
                frame!!
                val fields = listOf(
                    "zoom" to frame.zoom, "sheetX" to frame.sheetX, "sheetWidth" to frame.sheetWidth,
                    "textLeft" to frame.textLeft, "textRight" to frame.textRight, "textTop" to frame.textTop,
                )
                for ((key, value) in fields) assertEquals("$name $key", (expected[key] as Number).toDouble(), value, 0.001)
            }
        }
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun wideCases() {
        val cases = root()["wide"] as List<Map<String, Any?>>
        assertEquals(8, cases.size)
        for (c in cases) {
            val width = (c["width"] as Number).toDouble()
            val height = (c["height"] as Number).toDouble()
            assertEquals("$width × $height", c["expected"], OfficeLayout.isWideWindow(width, height))
        }
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun oldChromeCasesStayInThePhoneLayout() {
        for (c in root()["chrome"] as List<Map<String, Any?>>) {
            val i = c["input"] as Map<String, Any?>
            val name = c["name"] as String
            val chrome = OfficeLayout.chrome(
                OfficeLayout.Input(
                    width = (i["width"] as Number).toDouble(), height = (i["height"] as Number).toDouble(), keyboard = (i["keyboard"] as Number).toDouble(),
                    textWidthTwips = i["textWidthTwips"] as Int, editingCell = i["editingCell"] as Boolean,
                    formatOpen = i["formatOpen"] as Boolean, saveError = i["saveError"] as Boolean,
                ),
            )
            assertEquals(name, OfficeLayout.Mode.PHONE, chrome.mode)
            assertNull(name, chrome.page)
            assertTrue(name, chrome.showsKeyboardBar)
        }
    }

    @Test fun theZoomRoundsDownAndStopsAtOne() {
        assertEquals("never above 1:1", 1.0, OfficeLayout.zoom(2000.0, OfficeLayout.LETTER_PAGE), 0.0)
        assertEquals("826 of 826.2", 0.99, OfficeLayout.zoom(874.0, OfficeLayout.LETTER_PAGE), 1e-12)
        assertEquals(0.74, OfficeLayout.zoom(667.0, OfficeLayout.LETTER_PAGE), 1e-12)
        assertEquals(0.75, OfficeLayout.zoom(668.0, OfficeLayout.LETTER_PAGE), 1e-12)
        assertEquals(0.75, OfficeLayout.MIN_PAGE_ZOOM, 0.0)
    }
}
