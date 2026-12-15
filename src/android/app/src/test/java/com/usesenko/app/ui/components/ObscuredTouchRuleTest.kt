package com.usesenko.app.ui.components

import android.view.MotionEvent
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** A control that sends a draft another app wrote drops taps that came through a window drawn over Senko. */
class ObscuredTouchRuleTest {
    @Test fun anObscuredTapIsDroppedWhileArmed() {
        assertTrue(ObscuredTouchGuard.drops(MotionEvent.FLAG_WINDOW_IS_OBSCURED, armed = true))
        assertTrue(ObscuredTouchGuard.drops(MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED, armed = true))
        assertFalse(ObscuredTouchGuard.drops(0, armed = true))
        assertFalse("after the person edits the draft", ObscuredTouchGuard.drops(MotionEvent.FLAG_WINDOW_IS_OBSCURED, armed = false))
    }
}
