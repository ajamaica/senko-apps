package com.usesenko.app.code.senko

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredWidth
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.code.senko.cards.CodeDiffCard
import com.usesenko.app.code.senko.cards.CodeDiffCardView
import com.usesenko.app.ui.theme.SenkoTheme
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Phase 3 final fix wave, Android: what needs the device's drawing. iOS twin: CodeFinalFixTests' rendering cases. */
@RunWith(AndroidJUnit4::class)
class CodeFinalFixDeviceTest {
    @get:Rule val rule = createComposeRule()

    /**
     * Final I3: in an Arabic (right-to-left) layout a diff card's counts read `+2 −1`, left to right: the green count's
     * ink is left of the red one's (before the fix the Row put `+2` on the right and the signs after the digits).
     */
    @Test fun diffCountsReadLeftToRightInArabic() {
        val card = CodeDiffCard("src/a.kt", emptyList(), added = 2, removed = 1, truncated = false, revisionAfter = 1, state = CodeDiffCard.State.KEPT)
        rule.setContent {
            SenkoTheme(darkTheme = false) {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    Box(Modifier.requiredWidth(360.dp).testTag("t.card")) {
                        CodeDiffCardView(card, enabled = true, undoOffered = false, onOpen = {}, onKeep = {}, onUndo = {}, onAccept = {}, onReject = {})
                    }
                }
            }
        }
        rule.waitForIdle()
        val bitmap = rule.onNodeWithTag("code.card.diff.counts", useUnmergedTree = true).captureToImage().asAndroidBitmap()
        fun centre(target: Int): Double {
            var sum = 0L
            var count = 0
            for (y in 0 until bitmap.height) for (x in 0 until bitmap.width) {
                val p = bitmap.getPixel(x, y)
                val d = Math.abs(((p shr 16) and 0xFF) - ((target shr 16) and 0xFF)) + Math.abs(((p shr 8) and 0xFF) - ((target shr 8) and 0xFF)) +
                    Math.abs((p and 0xFF) - (target and 0xFF))
                if (d < 60) { sum += x; count++ }
            }
            assertTrue("no ink of ${Integer.toHexString(target)}", count > 0)
            return sum.toDouble() / count
        }
        val added = centre(0x4C6B2F)
        val removed = centre(0xA1301F)
        assertTrue("+2 left of −1: added at $added, removed at $removed", added < removed)
    }
}
