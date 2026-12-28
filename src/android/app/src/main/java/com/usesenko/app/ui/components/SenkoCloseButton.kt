package com.usesenko.app.ui.components

import com.usesenko.app.ui.theme.SenkoBorder
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.Offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.senkoPress

/** Visible geometry is separate from the 48dp interactive target. */
object SenkoControlMetrics {
    val Diameter = SenkoControl.Circle.diameter
    val Glyph = SenkoControl.Circle.glyph
    val HitArea = SenkoControl.hitArea
}

/**
 * The X that closes every screen Home opens (Camera, Browser, Files, Voice, Office, Production), like
 * iOS's glass xmark: a 40dp circle with a hairline inside a 48dp touch target. History keeps its own control.
 */
@Composable
fun SenkoCloseButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    description: String = stringResource(R.string.common_close),
) = SenkoCircleButton(Icons.Outlined.Close, description, onClick, modifier, enabled)

/**
 * The same circle for the bar's other buttons (+, …), so a screen's top corners match. [filled] is the main action of a
 * bar (Videos' Play/Pause): an ember disc with an onPrimary glyph, raised with a dimmed glyph when disabled; with
 * [progress] (0…1) the disc is raised and an ember ring fills around an ember glyph (Play's preparing ring).
 * [glyphSize] is the glyph's size, one of the icon tokens only (18, `control`, by default; a transport glyph is 24,
 * `SenkoIconSize.large`).
 * [tone] is the plain form's colour role, on tokens only (see [SenkoCircleTone]). [colors] is for a dark surface the
 * tokens do not cover (the camera's and gallery's glass over media, the terminal's own palette): it replaces the
 * tone, and its call carries a named exception marker (Camera and media overlays, or Terminal).
 */
@Composable
fun SenkoCircleButton(
    icon: ImageVector,
    description: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    tone: SenkoCircleTone = SenkoCircleTone.Ink,
    filled: Boolean = false,
    progress: Float? = null,
    glyphSize: Dp = SenkoControlMetrics.Glyph,
    colors: SenkoCircleColors? = null,
) {
    SenkoIconSize.requireToken(glyphSize)
    val scheme = MaterialTheme.colorScheme
    val plain = colors ?: tone.colors()
    // The filled form: an ember disc with an onPrimary glyph; raised with a dimmed ink glyph while it can't act; raised
    // with an ember glyph inside the ring while [progress] runs. The plain form: the tone's colours with a hairline.
    val disc = when {
        !filled -> plain.container
        progress != null || !enabled -> scheme.surfaceContainerHigh
        else -> scheme.primary
    }
    val glyph = when {
        !filled -> if (enabled) plain.content else plain.content.copy(alpha = SenkoOpacity.disabled)
        progress != null -> scheme.primary
        enabled -> scheme.onPrimary
        else -> scheme.onSurface.copy(alpha = SenkoOpacity.disabled)
    }
    val presses = remember { MutableInteractionSource() }
    Box(
        modifier.size(SenkoControlMetrics.HitArea).clip(CircleShape)
            .clickable(presses, LocalIndication.current, enabled = enabled, role = Role.Button, onClick = onClick).semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) {
        Box(Modifier.size(SenkoControlMetrics.Diameter).senkoPress(presses).clip(CircleShape).background(disc, CircleShape)
            .then(if (filled) Modifier else Modifier.border(SenkoBorder.hairline, plain.border, CircleShape)), contentAlignment = Alignment.Center) {
            if (progress != null) {
                val ember = scheme.primary
                // No easing of its own: the caller reports progress as it goes, so nothing to turn off for Remove animations.
                Canvas(Modifier.matchParentSize().padding(SenkoBorder.strong).testTag("senko-circle-ring")) {
                    val stroke = RING_WIDTH.toPx()
                    val arc = Size(size.width - stroke, size.height - stroke)
                    val topLeft = Offset(stroke / 2, stroke / 2)
                    drawArc(ember.copy(alpha = RING_TRACK_ALPHA), 0f, 360f, false, topLeft, arc, style = Stroke(stroke))
                    drawArc(ember, -90f, 360f * progress.coerceIn(0.02f, 1f), false, topLeft, arc, style = Stroke(stroke, cap = StrokeCap.Round))
                }
            }
            Icon(icon, null, modifier = Modifier.size(glyphSize), tint = glyph)
        }
    }
}

/** The filled circle's progress ring: 4 dp wide over a 20 % ember track. */
private val RING_WIDTH = 4.dp
private const val RING_TRACK_ALPHA = 0.2f

/**
 * The plain circle's colour roles, all tokens: [Ink] (the `surface` well, an ink glyph and a `line` hairline; the
 * default), [Ember] (the same circle with an ember glyph: a Done check, the task shortcuts' +) and [EmberDisc] (an
 * ember disc with an `onEmber` glyph that keeps the disc when disabled and dims the glyph: Photos' crop, move and
 * panel confirm). The main action of a bar that turns raised while it can't act is `filled`, not a tone.
 */
enum class SenkoCircleTone {
    Ink, Ember, EmberDisc;

    @Composable
    internal fun colors(): SenkoCircleColors {
        val scheme = MaterialTheme.colorScheme
        return when (this) {
            Ink -> SenkoCircleColors(scheme.surfaceContainer, scheme.onSurface, scheme.outlineVariant)
            Ember -> SenkoCircleColors(scheme.surfaceContainer, scheme.primary, scheme.outlineVariant)
            EmberDisc -> SenkoCircleColors(scheme.primary, scheme.onPrimary, scheme.primary)
        }
    }
}

/** A plain circle's colours off the tokens: only under a named exception marker at the call (see [SenkoCircleButton]). */
class SenkoCircleColors(val container: Color, val content: Color, val border: Color)
