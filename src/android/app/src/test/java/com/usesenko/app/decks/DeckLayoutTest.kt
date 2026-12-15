package com.usesenko.app.decks

import org.junit.Assert.*
import org.junit.Test

class DeckLayoutTest {
    @Test fun verticalAndTabletopFoldsKeepControlsInUsableRegions() {
        assertEquals(DeckLayout.Rect(520,0,1200,900),DeckLayout.safeRegion(1200,900,listOf(DeckLayout.Rect(500,0,520,900))))
        assertEquals(DeckLayout.Rect(0,450,1000,1200),DeckLayout.safeRegion(1000,1200,listOf(DeckLayout.Rect(0,430,1000,450))))
    }
    @Test fun separatingLinesAndOutOfWindowFeaturesRemainBounded() {
        assertEquals(DeckLayout.Rect(0,0,600,900),DeckLayout.safeRegion(1200,900,listOf(DeckLayout.Rect(600,0,600,900))))
        assertEquals(DeckLayout.Rect(0,0,390,844),DeckLayout.safeRegion(390,844,listOf(DeckLayout.Rect(500,0,510,844))))
    }
    @Test fun foldingAndUnfoldingDoNotDependOnADeviceWidthHeuristic() {
        val hinge = DeckLayout.Rect(360,0,384,800)
        val folded = DeckLayout.safeRegion(744,800,listOf(hinge))
        assertTrue(folded.right <= hinge.left || folded.left >= hinge.right)
        assertEquals(DeckLayout.Rect(0,0,744,800),DeckLayout.safeRegion(744,800,emptyList()))
    }
}
