package com.usesenko.app.images

import org.junit.Assert.*
import org.junit.Test

/** The canvas menu and command-form preview rules (iOS twins: ImagesMenuAction, ImagesEditorModel.previewsByDefault). */
class ImagesMenuTest {
    @Test fun menuItemsRunTheLayerCommandsUnderTheirTags() {
        val expected = mapOf(
            ImagesMenuAction.CUT to ("images.menu.cut" to "edit.cut"),
            ImagesMenuAction.COPY to ("images.menu.copy" to "edit.copy"),
            ImagesMenuAction.PASTE to ("images.menu.paste" to "edit.paste"),
            ImagesMenuAction.DUPLICATE to ("images.menu.duplicate" to "layer.duplicate"),
            ImagesMenuAction.DELETE to ("images.menu.delete" to "layer.delete"),
            ImagesMenuAction.BRING_TO_FRONT to ("images.menu.bringToFront" to "layer.arrange.bringToFront"),
            ImagesMenuAction.BRING_FORWARD to ("images.menu.bringForward" to "layer.arrange.bringForward"),
            ImagesMenuAction.SEND_BACKWARD to ("images.menu.sendBackward" to "layer.arrange.sendBackward"),
            ImagesMenuAction.SEND_TO_BACK to ("images.menu.sendToBack" to "layer.arrange.sendToBack"),
            ImagesMenuAction.EDIT_CONTENTS to ("images.menu.editContents" to "layer.smartObjects.editContents"),
            ImagesMenuAction.ASK_SENKO to ("images.menu.askSenko" to "senko.ask"),
        )
        assertEquals(expected.keys.toList(), ImagesMenuAction.entries)
        expected.forEach { (action, pair) -> assertEquals(pair.first, action.tag); assertEquals(pair.second, action.command) }
        assertEquals(listOf(ImagesMenuAction.BRING_TO_FRONT, ImagesMenuAction.BRING_FORWARD, ImagesMenuAction.SEND_BACKWARD, ImagesMenuAction.SEND_TO_BACK), ImagesMenuAction.arrange)
        assertEquals("images.menu.arrange", ImagesMenu.ARRANGE_TAG)
    }

    @Test fun askSenkoEndsTheMenuAndRunsNoCommand() {
        val idle = ImagesState(identity = ImageIdentity(java.util.UUID.randomUUID(), 1, 1), document = org.json.JSONObject().put("layers", org.json.JSONArray()))
        assertEquals(ImagesMenuAction.ASK_SENKO, ImagesMenu.items(idle).last())
        // Not in the registry: always on while nothing else runs (it only opens the card).
        assertTrue(ImagesMenu.enabled(idle, ImagesMenuAction.ASK_SENKO))
        assertFalse(ImagesMenu.enabled(idle.copy(busy = true), ImagesMenuAction.ASK_SENKO))
        assertFalse(ImagesMenu.enabled(idle.copy(identity = null), ImagesMenuAction.ASK_SENKO))
        assertTrue(ImagesMenuAction.ASK_SENKO !in ImagesMenuAction.arrange)
    }

    @Test fun menuOpensOnlyWhereAPressDoesNotDraw() {
        val open = setOf(ImagesTools.Inspector.NONE, ImagesTools.Inspector.MOVE, ImagesTools.Inspector.LAYERS, ImagesTools.Inspector.ADJUST,
            ImagesTools.Inspector.EFFECTS, ImagesTools.Inspector.CHANNELS, ImagesTools.Inspector.COMMANDS)
        ImagesTools.Inspector.entries.forEach { assertEquals(it.name, it in open, ImagesMenu.allowed(it, sampling = false)) }
        assertFalse("The armed eyedropper samples instead", ImagesMenu.allowed(ImagesTools.Inspector.MOVE, sampling = true))
    }

    @Test fun previewStartsOnOnlyForPixelLooks() {
        assertTrue(ImagesModel.previewsByDefault("image.adjustments.hueSaturation", 1_000_000))
        assertTrue(ImagesModel.previewsByDefault("filter.blur.gaussianBlur", 12_000_000))
        assertFalse(ImagesModel.previewsByDefault("filter.blur.gaussianBlur", 12_000_001))
        listOf("image.imageSize", "image.canvasSize", "image.rotate", "image.trim", "layer.duplicate", "edit.fill", "layer.setAdjustment").forEach {
            assertFalse(it, ImagesModel.previewsByDefault(it, 100))
        }
    }

    @Test fun aPressGoesStaleWhenOvertakenOrAfterTenSeconds() {
        var now = 1_000L
        val presses = ImagesMenuPresses(clock = { now })
        val first = presses.press()
        assertTrue(first.live)
        now += 9_999
        assertTrue("Still waiting under 10 s", first.live)
        now += 1
        assertFalse("10 s behind the worker: dropped", first.live)
        val second = presses.press()
        assertTrue(second.live)
        presses.press()
        assertFalse("A newer press overtakes it", second.live)
        val third = presses.press(); presses.invalidate()
        assertFalse("The menu went away", third.live)
    }

    @Test fun commandsThatResizeTheCanvasHaveNoLivePreview() {
        listOf("image.imageSize", "image.canvasSize", "image.crop", "image.trim", "image.revealAll", "image.duplicate",
            "image.imageRotation.90cw", "image.imageRotation.90ccw", "image.imageRotation.arbitrary").forEach { assertFalse(it, ImagesModel.previewable(it)) }
        listOf("image.adjustments.invert", "filter.blur.gaussianBlur", "image.imageRotation.180", "image.imageRotation.flipCanvasHorizontal",
            "edit.fill", "layer.setAdjustment").forEach { assertTrue(it, ImagesModel.previewable(it)) }
    }
}
