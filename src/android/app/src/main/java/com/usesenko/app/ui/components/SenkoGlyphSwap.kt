package com.usesenko.app.ui.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.clearAndSetSemantics
import com.usesenko.app.ui.theme.LocalReduceMotion
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.senkoSpec

/** The two ways one glyph takes another's place. */
enum class SenkoGlyphSwapStyle {
    /** An outline and filled pair: the filled glyph fades in and grows. */
    Toggle,

    /** Two different actions, such as Send and Stop: the old glyph turns and shrinks as the new one grows. */
    Replace,
}

/** How one of the two stacked glyphs looks. */
data class SenkoGlyphLayer(val alpha: Float, val scale: Float, val degrees: Float)

/** The size a glyph shrinks to and grows from when replaced. */
private const val REPLACE_SCALE = 0.5f

/** How far the replaced "off" glyph turns. */
private const val REPLACE_DEGREES = 90f

/** Both glyphs' resting looks for a state, as (off, on). Reduced motion leaves only the alpha to differ. */
fun SenkoGlyphSwapStyle.layers(on: Boolean, reduceMotion: Boolean): Pair<SenkoGlyphLayer, SenkoGlyphLayer> {
    val shown = SenkoGlyphLayer(alpha = 1f, scale = 1f, degrees = 0f)
    var hiddenOff = SenkoGlyphLayer(alpha = 0f, scale = 1f, degrees = 0f)
    var hiddenOn = hiddenOff
    if (!reduceMotion) {
        when (this) {
            SenkoGlyphSwapStyle.Toggle -> hiddenOn = hiddenOn.copy(scale = SenkoMotion.SWAP_SCALE)
            SenkoGlyphSwapStyle.Replace -> {
                hiddenOff = hiddenOff.copy(scale = REPLACE_SCALE, degrees = REPLACE_DEGREES)
                hiddenOn = hiddenOn.copy(scale = REPLACE_SCALE)
            }
        }
    }
    return if (on) hiddenOff to shown else shown to hiddenOn
}

/**
 * Swaps one glyph for another in place. Both stay stacked, so a swap interrupted by the next one reverses from
 * wherever it is. The hidden glyph is hidden from accessibility; the caller's control names the state.
 */
@Composable
fun SenkoGlyphSwap(
    on: Boolean,
    modifier: Modifier = Modifier,
    style: SenkoGlyphSwapStyle = SenkoGlyphSwapStyle.Toggle,
    off: @Composable () -> Unit,
    onGlyph: @Composable () -> Unit,
) {
    val (offLook, onLook) = style.layers(on, LocalReduceMotion.current)
    Box(modifier, contentAlignment = Alignment.Center) {
        GlyphLayer(offLook, style, hidden = on, off)
        GlyphLayer(onLook, style, hidden = !on, onGlyph)
    }
}

@Composable
private fun GlyphLayer(look: SenkoGlyphLayer, style: SenkoGlyphSwapStyle, hidden: Boolean, glyph: @Composable () -> Unit) {
    val fade = if (style == SenkoGlyphSwapStyle.Toggle) SenkoMotion.QUICK else SenkoMotion.STANDARD
    // A plain fade, which the reduced-motion rule leaves alone. With animations off in the system settings Compose
    // lands it at once.
    val alpha = animateFloatAsState(look.alpha, SenkoMotion.tween(fade), label = "glyphAlpha")
    val scale = animateFloatAsState(look.scale, senkoSpec(SenkoMotion.STANDARD), label = "glyphScale")
    val degrees = animateFloatAsState(look.degrees, senkoSpec(SenkoMotion.STANDARD), label = "glyphDegrees")
    val layer = Modifier.graphicsLayer {
        this.alpha = alpha.value
        scaleX = scale.value
        scaleY = scale.value
        rotationZ = degrees.value
    }
    Box(if (hidden) layer.clearAndSetSemantics {} else layer) { glyph() }
}
