package com.usesenko.app.ui.theme

import android.os.Build
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback

/** What happened, not how it should feel: [SenkoHaptics] picks the system effect. */
enum class SenkoHaptic {
    /** A value or choice changed under the finger: a mode, a chip, a snap point. */
    Selection,
    /** A drag passed the point where letting go will act: swipe rows, swipe to send. */
    ThresholdCrossed,
    /** A long press took hold. `combinedClickable` already gives this one itself. */
    LongPress,
    /** A press on a control with no click feedback of its own, such as the shutter. */
    Press,
    /** Something was done: copied, saved. */
    Confirm,
    /** Something was refused or failed. */
    Reject,
}

/** The one place Senko asks for haptic feedback; get it with [rememberSenkoHaptics]. */
class SenkoHaptics(private val feedback: HapticFeedback, private val sdk: Int = Build.VERSION.SDK_INT) {
    fun perform(event: SenkoHaptic) = feedback.performHapticFeedback(type(event, sdk))
    fun selection() = perform(SenkoHaptic.Selection)
    fun thresholdCrossed() = perform(SenkoHaptic.ThresholdCrossed)
    fun longPress() = perform(SenkoHaptic.LongPress)
    fun press() = perform(SenkoHaptic.Press)
    fun confirm() = perform(SenkoHaptic.Confirm)
    fun reject() = perform(SenkoHaptic.Reject)

    companion object {
        /**
         * Android ignores an effect it does not know, so each event falls back to an older one where its own
         * is missing: confirm and reject arrived in Android 11, ticks and gesture thresholds in Android 14.
         */
        internal fun type(event: SenkoHaptic, sdk: Int): HapticFeedbackType = when (event) {
            SenkoHaptic.Selection -> if (sdk >= 34) HapticFeedbackType.SegmentTick else HapticFeedbackType.TextHandleMove
            SenkoHaptic.ThresholdCrossed -> if (sdk >= 34) HapticFeedbackType.GestureThresholdActivate else HapticFeedbackType.ContextClick
            SenkoHaptic.LongPress -> HapticFeedbackType.LongPress
            SenkoHaptic.Press -> HapticFeedbackType.VirtualKey
            SenkoHaptic.Confirm -> if (sdk >= 30) HapticFeedbackType.Confirm else HapticFeedbackType.ContextClick
            SenkoHaptic.Reject -> if (sdk >= 30) HapticFeedbackType.Reject else HapticFeedbackType.LongPress
        }
    }
}

@Composable
fun rememberSenkoHaptics(): SenkoHaptics {
    val feedback = LocalHapticFeedback.current
    return remember(feedback) { SenkoHaptics(feedback) }
}
