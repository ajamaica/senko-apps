package com.usesenko.app.ui.camera

import org.junit.Assert.*
import org.junit.Test
import kotlin.math.PI
import kotlin.math.hypot

class CameraLiveTextTest {
    private fun p(x: Number, y: Number) = CameraPoint(x.toFloat(), y.toFloat())

    @Test fun quadGeometryFollowsTiltedText() {
        val quad = CameraQuad(p(0, 0), p(100, 100), p(90, 110), p(-10, 10))
        assertEquals(PI / 4, quad.angle, 0.0001)
        assertEquals(hypot(100f, 100f), quad.width, 0.001f)
        assertEquals(hypot(10f, 10f), quad.height, 0.001f)
        assertEquals(p(45, 55), quad.center)
        assertTrue(quad.contains(p(45, 55)))
        assertFalse(quad.contains(p(90, 10)))
    }

    @Test fun liveTranscriptUsesReadingOrderAndTranslations() {
        fun line(x: Float, y: Float, text: String) = CameraTextLine(CameraQuad(p(x, y), p(x + 50, y), p(x + 50, y + 20), p(x, y + 20)), text)
        val lines = listOf(line(0f, 100f, "Abierto"), line(60f, 2f, "Tienda"), line(0f, 0f, "La"))
        assertEquals("La\nTienda\nAbierto", CameraLiveText.transcript(lines))
        assertEquals("La\nTienda\nOpen", CameraLiveText.transcript(lines, mapOf("Abierto" to "Open")))
        assertEquals("Gran Vía", CameraLiveText.translationKey("  Gran \n  Vía "))
        assertNull(CameraLiveText.translationKey("12:30 — 4.50€"))
    }

    @Test fun subjectLabelSkipsBroadAndUnsureLabels() {
        assertEquals("cup", CameraLiveText.subjectLabel(listOf("Room" to 0.95f, "Cup" to 0.8f, "Plant" to 0.75f)))
        assertNull(CameraLiveText.subjectLabel(listOf("Cup" to 0.5f)))
        assertNull(CameraLiveText.subjectLabel(emptyList()))
    }

    @Test fun onlyWebLinksOpen() {
        assertEquals("https://senko.computer/a", CameraLiveText.webLink(" https://senko.computer/a "))
        assertNull(CameraLiveText.webLink("javascript:alert(1)"))
        assertNull(CameraLiveText.webLink("WIFI:S:home;P:secret;;"))
        assertEquals("senko.computer", CameraLiveText.host("https://www.senko.computer/a"))
    }

    @Test fun textActionsFindContactDetails() {
        val kinds = { text: String -> cameraTextActions(text).map { it.kind } }
        assertEquals(listOf(CameraTextActionKind.EMAIL), kinds("Write to hello@senko.computer"))
        assertEquals(CameraTextAction(CameraTextActionKind.LINK, "https://senko.computer/help"), cameraTextActions("Visit senko.computer/help.").single())
        assertEquals(CameraTextAction(CameraTextActionKind.PHONE, "+15551234567"), cameraTextActions("Call +1 (555) 123-4567").single())
        assertEquals(listOf(CameraTextActionKind.ADDRESS), kinds("221 Baker Street"))
        assertTrue(cameraTextActions("Open 12:30 — 4.50€").isEmpty())
    }

    @Test fun zoomPresetsAndLabels() {
        assertEquals(listOf(0.5f, 1f, 2f, 5f), cameraZoomPresets(0.5f, 10f))
        assertEquals(listOf(1f, 2f), cameraZoomPresets(1f, 4f))
        assertEquals(listOf(1f), cameraZoomPresets(1f, 1f))
        assertTrue(cameraZoomPresets(Float.NaN, 2f).isEmpty())
        assertEquals(".5", cameraZoomLabel(0.5f))
        assertEquals("2", cameraZoomLabel(2f))
        assertEquals("1.4", cameraZoomLabel(1.42f))
    }
}
