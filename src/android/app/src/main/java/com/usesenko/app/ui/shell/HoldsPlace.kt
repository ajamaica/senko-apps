package com.usesenko.app.ui.shell

import androidx.compose.foundation.focusGroup
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.clearAndSetSemantics

/**
 * A strip or dock under Ask Senko's sheet: not [shown], it keeps its room, so what is above it doesn't resize, but takes no
 * touches, no TalkBack and no keyboard focus (Tab and the D-pad pass it by). iOS twin: SlidesStripVisibility.
 */
fun Modifier.holdsPlace(shown: Boolean): Modifier = if (shown) this else this.alpha(0f).clearAndSetSemantics {}
    .pointerInput(Unit) {
        awaitPointerEventScope { while (true) awaitPointerEvent(PointerEventPass.Initial).changes.forEach { it.consume() } }
    }
    .focusProperties { canFocus = false; onEnter = { cancelFocusChange() } }.focusGroup()
