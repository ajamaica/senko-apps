package com.usesenko.app.ui.onboarding

import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The onboarding pictures are cropped around their paper model, not around the middle of the file. */
class IdentityPictureCropTest {
    private fun place(focus: Float, picture: IntSize, box: IntSize, direction: LayoutDirection = LayoutDirection.Ltr) =
        IdentityPictureCrop(focus).align(picture, box, direction)

    @Test
    fun `the model's centre sits in the middle of the box`() {
        // A 1000 x 1250 picture covering a 400 x 200 box is drawn 400 x 500; a focus at 60% is 300 down the picture.
        assertEquals(IntOffset(0, -200), place(0.6f, IntSize(400, 500), IntSize(400, 200)))
    }

    @Test
    fun `the picture never leaves a gap at its top or bottom`() {
        assertEquals(IntOffset(0, 0), place(0.05f, IntSize(400, 500), IntSize(400, 200)))
        assertEquals(IntOffset(0, -300), place(0.95f, IntSize(400, 500), IntSize(400, 200)))
    }

    @Test
    fun `a box taller than the picture's shape keeps the model centred across`() {
        // Covering a 200 x 500 box draws the picture 400 x 500: it overhangs evenly on both sides, in either direction.
        assertEquals(IntOffset(-100, 0), place(0.5f, IntSize(400, 500), IntSize(200, 500)))
        assertEquals(IntOffset(-100, 0), place(0.5f, IntSize(400, 500), IntSize(200, 500), LayoutDirection.Rtl))
    }

    @Test
    fun `the picture box takes the room it is offered between its widest and tallest shape`() {
        // 300 wide: 150 tall at the widest shape, 200 at the tallest.
        assertEquals(150, identityPictureHeight(300, null))
        assertEquals(150, identityPictureHeight(300, 90))
        assertEquals(180, identityPictureHeight(300, 180))
        assertEquals(200, identityPictureHeight(300, 400))
    }

    @Test
    fun `each of the six pictures has a focus inside it`() {
        assertEquals(6, IdentityPictureFocus.size)
        assertTrue(IdentityPictureFocus.all { it > 0f && it < 1f })
    }
}
