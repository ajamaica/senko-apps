package com.usesenko.app.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.delay

/** What [SenkoPassingNoteHost] draws now. A new [id] per `show`, so a replaced note restarts its timer. */
internal class SenkoPassingNote(val id: Long, val text: String, val icon: ImageVector, val durationMillis: Long)

/** Holds the one passing note on screen: `show` replaces whatever is there. */
class SenkoPassingNoteState {
    internal var current by mutableStateOf<SenkoPassingNote?>(null)
        private set
    private var counter = 0L

    fun show(text: String, icon: ImageVector, durationMillis: Long = SenkoMotion.TOAST_SHORT.toLong()) {
        counter += 1
        current = SenkoPassingNote(counter, text, icon, durationMillis)
    }

    internal fun clear(id: Long) { if (current?.id == id) current = null }
}

@Composable
fun rememberSenkoPassingNoteState(): SenkoPassingNoteState = remember { SenkoPassingNoteState() }

/**
 * The note host of the screen around nested content that cannot take a parameter (Markdown in a message, the chat's
 * selection bar). Every place that hosts that content provides it beside a [SenkoPassingNoteHost]; reading it with no
 * provider throws, so a note can never be dropped silently.
 */
val LocalSenkoPassingNotes = staticCompositionLocalOf<SenkoPassingNoteState> {
    error("No SenkoPassingNoteHost: provide LocalSenkoPassingNotes where this content is hosted")
}

/**
 * Senko Style 1.0 passing note: a light `surface` capsule with a `line` border, a 16 dp ink icon, ink text and a soft
 * shadow. Place the host where the note should sit; it draws nothing while there is no note, fades in and rises
 * `motion.rise` over `motion.standard`, fades out over `motion.quick` (no movement and no fade under reduce motion),
 * and is read out through a polite live region. A note that replaces one still showing takes its place at once.
 */
@Composable
fun SenkoPassingNoteHost(state: SenkoPassingNoteState, modifier: Modifier = Modifier) {
    val note = state.current
    // The last note stays drawn while it fades out (a plain holder: no state written during composition).
    val last = remember { arrayOfNulls<SenkoPassingNote>(1) }
    if (note != null) last[0] = note
    val shown = last[0]
    if (note != null) {
        LaunchedEffect(note.id) {
            delay(note.durationMillis)
            state.clear(note.id)
        }
    }
    val reduceMotion = LocalReduceMotion.current
    val risePx = with(LocalDensity.current) { SenkoMotion.RISE.dp.roundToPx() }
    AnimatedVisibility(
        visible = note != null, modifier = modifier,
        enter = if (reduceMotion) EnterTransition.None else SenkoMotion.fadeIn(SenkoMotion.STANDARD) +
            slideInVertically(SenkoMotion.tween(SenkoMotion.STANDARD)) { risePx },
        exit = if (reduceMotion) ExitTransition.None else SenkoMotion.fadeOut(SenkoMotion.exitOf(SenkoMotion.STANDARD)),
    ) {
        if (shown != null) PassingNoteCapsule(shown)
    }
}

@Composable
private fun PassingNoteCapsule(note: SenkoPassingNote) {
    val colors = MaterialTheme.colorScheme
    Row(
        Modifier.shadow(SenkoElevation.raised, CircleShape, ambientColor = LocalSenkoPalette.current.shadow, spotColor = LocalSenkoPalette.current.shadow)
            .background(colors.surfaceContainer, CircleShape).border(SenkoBorder.regular, colors.outlineVariant, CircleShape)
            .padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s10)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }
            .testTag("senko-passing-note"),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(note.icon, null, Modifier.size(SenkoIconSize.inline), tint = colors.onSurface)
        Spacer(Modifier.width(SenkoSpace.s8))
        Text(note.text, style = SenkoType.emphasis(SenkoType.footnote), color = colors.onSurface)
    }
}
