package com.usesenko.app.office.shell

import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.editor.panel.EditorChatPanelPlacement
import com.usesenko.app.ui.editor.panel.rememberVerticalHinge

/** Where Ask Senko's panel sits over an editor on the Office shell, and the room the editor leaves it ([beside]). */
class OfficeAskPlace internal constructor(
    /** The phone's sheet, over the editor's foot. */
    val isSheet: Boolean,
    /** The vertical hinge the panel may sit beyond, window px. */
    val hinge: IntRange?,
    val beside: Modifier,
) {
    companion object {
        /** What the editor gives up beside a vertical [hinge] (window px, inclusive): the pane after it in reading order, and the hinge band. */
        fun hingePadding(hinge: IntRange, windowWidthPx: Int, rtl: Boolean): Int =
            (if (rtl) hinge.last + 1 else windowWidthPx - hinge.first).coerceAtLeast(0)
    }
}

/**
 * The phone's sheet over the editor below the bar; a side column on the trailing edge of a tablet-sized window, with the
 * editor narrowed beside it; beyond a vertical hinge, the pane after it in reading order, with the editor in the
 * reading-start pane. The editor only gets narrower on the panel's side, so its canvas keeps its place and its scroll; the
 * bar stays reachable throughout. [hinge]: null for an editor that keeps clear of the fold itself.
 */
@Composable
fun rememberOfficeAskPlace(open: Boolean, hinge: IntRange? = rememberVerticalHinge()): OfficeAskPlace {
    val configuration = LocalConfiguration.current
    val rtl = LocalLayoutDirection.current.startsOnRight
    val window = LocalView.current.rootView.width
    val placement = EditorChatPanelPlacement.resolve(configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(), hinge, window, rtl)
    val beside = when {
        !open -> Modifier
        placement is EditorChatPanelPlacement.Side -> Modifier.padding(end = placement.widthDp.dp)
        placement is EditorChatPanelPlacement.BeyondHinge && hinge != null -> {
            val pane = with(LocalDensity.current) { OfficeAskPlace.hingePadding(hinge, window, rtl).toDp() }
            if (rtl) Modifier.absolutePadding(left = pane) else Modifier.absolutePadding(right = pane)
        }
        else -> Modifier
    }
    return OfficeAskPlace(open && placement == EditorChatPanelPlacement.Sheet, hinge, beside)
}
