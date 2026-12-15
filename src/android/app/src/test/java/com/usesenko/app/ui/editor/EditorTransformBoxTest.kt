package com.usesenko.app.ui.editor

import androidx.compose.ui.geometry.Offset
import com.usesenko.app.images.ImagesHandle
import com.usesenko.app.videos.VideoHandle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test

/** The shared transform box (Photos' Move, Videos' preview handles); twin of iOS `EditorTransformBoxTests`. */
class EditorTransformBoxTest {
    @Test fun chipSitsBelowLowestCorner() {
        val g = EditorTransformBoxGeometry
        val square = listOf(Offset(10f, 20f), Offset(110f, 20f), Offset(110f, 80f), Offset(10f, 80f))
        assertEquals(Offset(60f, 88f), g.chipTopCenter(square, 8f))
        // A rotated quad: the lowest corner sets y, the corners' horizontal extent sets x.
        val diamond = listOf(Offset(50f, 0f), Offset(100f, 50f), Offset(50f, 100f), Offset(0f, 50f))
        assertEquals(Offset(50f, 108f), g.chipTopCenter(diamond, 8f))
        assertEquals(Offset.Zero, g.chipTopCenter(emptyList(), 8f))
        assertEquals(8f, g.CHIP_GAP_DP)
    }

    @Test fun imagesAndVideoHandlesMapOneToOne() {
        for (h in ImagesHandle.entries) assertNotNull(h.wire, EditorBoxHandle.byWire(h.wire))
        for (h in VideoHandle.entries) assertEquals(h.wire, EditorBoxHandle.byWire(h.wire)?.wire)
        assertEquals(null, EditorBoxHandle.byWire("nowhere"))
        assertEquals("The knob draws last", EditorBoxHandle.Rotate, EditorBoxHandle.entries.last())
    }
}
