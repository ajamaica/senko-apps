package com.usesenko.app.ui.theme

import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import org.junit.Assert.assertEquals
import org.junit.Test

class SenkoHapticsTest {
    private fun performed(sdk: Int, act: SenkoHaptics.() -> Unit): List<HapticFeedbackType> {
        val seen = mutableListOf<HapticFeedbackType>()
        SenkoHaptics(object : HapticFeedback {
            override fun performHapticFeedback(hapticFeedbackType: HapticFeedbackType) { seen += hapticFeedbackType }
        }, sdk).act()
        return seen
    }

    @Test
    fun `each event has its own effect on current Android`() {
        assertEquals(
            listOf(HapticFeedbackType.SegmentTick, HapticFeedbackType.GestureThresholdActivate, HapticFeedbackType.LongPress,
                HapticFeedbackType.VirtualKey, HapticFeedbackType.Confirm, HapticFeedbackType.Reject),
            performed(sdk = 34) { selection(); thresholdCrossed(); longPress(); press(); confirm(); reject() },
        )
    }

    @Test
    fun `a swipe threshold is never a long press`() {
        for (sdk in listOf(26, 29, 30, 33, 34, 36)) {
            assertEquals(false, SenkoHaptics.type(SenkoHaptic.ThresholdCrossed, sdk) == HapticFeedbackType.LongPress)
        }
    }

    @Test
    fun `older Android gets an effect it knows`() {
        // Ticks and gesture thresholds arrived in Android 14, confirm and reject in Android 11.
        assertEquals(HapticFeedbackType.TextHandleMove, SenkoHaptics.type(SenkoHaptic.Selection, 33))
        assertEquals(HapticFeedbackType.ContextClick, SenkoHaptics.type(SenkoHaptic.ThresholdCrossed, 33))
        assertEquals(HapticFeedbackType.Confirm, SenkoHaptics.type(SenkoHaptic.Confirm, 30))
        assertEquals(HapticFeedbackType.ContextClick, SenkoHaptics.type(SenkoHaptic.Confirm, 29))
        assertEquals(HapticFeedbackType.LongPress, SenkoHaptics.type(SenkoHaptic.Reject, 29))
    }

    @Test
    fun `every event maps on every supported release`() {
        for (sdk in 26..36) for (event in SenkoHaptic.entries) SenkoHaptics.type(event, sdk)
    }
}
