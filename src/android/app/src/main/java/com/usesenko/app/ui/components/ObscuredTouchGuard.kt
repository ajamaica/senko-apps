package com.usesenko.app.ui.components

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.view.View
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.SemanticsPropertyKey
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.window.DialogWindowProvider

/**
 * For a dialog or sheet that lets the agent use something (a tool prompt, an action card, a settings change): a tap
 * that arrives through another app's window drawn over it is dropped (`filterTouchesWhenObscured`), and on Android 12+
 * other apps' overlay windows are hidden while it shows (`HIDE_OVERLAY_WINDOWS`, a normal install-time permission), so
 * an overlay cannot dress an Allow up as something else. Put it inside the dialog's content.
 */
object ObscuredTouchGuard {
    /** Test hook: whether the dialog's view drops obscured taps. */
    val Filtered = SemanticsPropertyKey<Boolean>("ObscuredTouchesFiltered")
    /** Test hook: whether the dialog's window hides other apps' overlays. */
    val OverlaysHidden = SemanticsPropertyKey<Boolean>("OverlaysHidden")

    private const val OBSCURED = android.view.MotionEvent.FLAG_WINDOW_IS_OBSCURED or android.view.MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED

    /** Whether a touch with these MotionEvent [flags] is dropped: while [armed], one that came through another window. */
    fun drops(flags: Int, armed: Boolean): Boolean = armed && flags and OBSCURED != 0

    /**
     * For one control on a screen that is not a dialog (the composer's Send when another app wrote the draft): while
     * [armed], taps that came through another app's window are consumed before the control sees them.
     */
    fun Modifier.dropObscuredTaps(armed: Boolean): Modifier = if (!armed) this else pointerInput(armed) {
        awaitPointerEventScope {
            while (true) {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                if (drops(event.motionEvent?.flags ?: 0, armed)) event.changes.forEach { it.consume() }
            }
        }
    }

    @Composable
    fun Guard() {
        val view = LocalView.current
        var filtered by remember { mutableStateOf(false) }
        var hidden by remember { mutableStateOf(false) }
        DisposableEffect(view) {
            view.filterTouchesWhenObscured = true
            view.rootView?.filterTouchesWhenObscured = true
            filtered = view.filterTouchesWhenObscured
            hidden = hideOverlays(view)
            onDispose { }
        }
        Box(Modifier.semantics { this[Filtered] = filtered; this[OverlaysHidden] = hidden })
    }

    private fun hideOverlays(view: View): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return false
        if (view.context.checkSelfPermission(Manifest.permission.HIDE_OVERLAY_WINDOWS) != PackageManager.PERMISSION_GRANTED) return false
        val window = (view.parent as? DialogWindowProvider)?.window
            ?: generateSequence(view.parent) { it.parent }.filterIsInstance<DialogWindowProvider>().firstOrNull()?.window
            ?: return false
        return runCatching { window.setHideOverlayWindows(true); true }.getOrDefault(false)
    }
}
