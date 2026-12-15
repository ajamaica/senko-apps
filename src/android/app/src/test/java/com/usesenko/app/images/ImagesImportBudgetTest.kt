package com.usesenko.app.images

import org.junit.Assert.*
import org.junit.Test

class ImagesImportBudgetTest {
    @Test fun photosWithinBudgetKeepTheirSize() {
        assertNull(ImagesImportBudget.fitted(6000, 4000))
        assertNull(ImagesImportBudget.fitted(16_384, 1))
    }
    @Test fun cameraFramesJustAboveBudgetScaleToFit() {
        // A 24.5 MP camera frame used to be refused outright.
        val (width, height) = checkNotNull(ImagesImportBudget.fitted(6048, 4046))
        assertTrue(width.toLong() * height <= ImagesImportBudget.MAX_PIXELS)
        assertEquals(6048.0 / 4046.0, width.toDouble() / height, 0.01)
        assertTrue(width > 5900)
        val (portraitW, portraitH) = checkNotNull(ImagesImportBudget.fitted(6048, 8064))
        assertTrue(portraitW.toLong() * portraitH <= ImagesImportBudget.MAX_PIXELS && portraitH > portraitW)
    }
    @Test fun longEdgesBeyondTheDimensionLimitScaleEvenWhenSmall() {
        assertEquals(16_384 to 8, ImagesImportBudget.fitted(20_000, 10))
    }
}
