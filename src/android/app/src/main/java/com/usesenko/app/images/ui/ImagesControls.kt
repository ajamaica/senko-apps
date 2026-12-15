package com.usesenko.app.images.ui

import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.R
import com.usesenko.app.ui.editor.EditorColorRow
import com.usesenko.app.ui.editor.EditorHex
import com.usesenko.app.ui.editor.EditorPanelHeader
import com.usesenko.app.ui.editor.EditorPrimaryAction
import com.usesenko.app.ui.editor.EditorSliderRow
import com.usesenko.app.ui.editor.EditorTextAction

/**
 * One blend mode. [layer] and [brush] are the engine's values and never change; [titleRes] is what people read.
 * Mirrors src/shared/images/ui/blend-modes.json (ImagesChromeTest keeps them equal).
 */
data class ImagesBlendMode(val title: String, val layer: String, val brush: String?, @StringRes val titleRes: Int)

object ImagesBlendModes {
    val all: List<ImagesBlendMode> = listOf(
        ImagesBlendMode("Normal", "Normal", "normal", R.string.images_blend_normal),
        ImagesBlendMode("Multiply", "Multiply", "multiply", R.string.images_blend_multiply),
        ImagesBlendMode("Screen", "Screen", "screen", R.string.images_blend_screen),
        ImagesBlendMode("Overlay", "Overlay", "overlay", R.string.images_blend_overlay),
        ImagesBlendMode("Soft Light", "Soft Light", null, R.string.images_blend_soft_light),
        ImagesBlendMode("Hard Light", "Hard Light", null, R.string.images_blend_hard_light),
        ImagesBlendMode("Darken", "Darken", "darken", R.string.images_blend_darken),
        ImagesBlendMode("Lighten", "Lighten", "lighten", R.string.images_blend_lighten),
        ImagesBlendMode("Difference", "Difference", "difference", R.string.images_blend_difference),
        ImagesBlendMode("Color", "Color", null, R.string.images_blend_color),
        ImagesBlendMode("Luminosity", "Luminosity", null, R.string.images_blend_luminosity),
    )
    /**
     * A group's own mode, and its default: only a group's Blend menu lists it, first, so a group can go back to it. Not
     * in [all] (blend-modes.json lists the modes any layer can take). iOS twin: ImagesBlendMode.passThrough.
     */
    val passThrough = ImagesBlendMode("Pass Through", "Pass Through", null, R.string.images_blend_pass_through)
    /** The Layers Blend menu: a group's starts with Pass Through. */
    fun menu(group: Boolean): List<ImagesBlendMode> = if (group) listOf(passThrough) + all else all
    fun forLayer(value: String): ImagesBlendMode? = all.firstOrNull { it.layer == value }
    fun forBrush(value: String): ImagesBlendMode? = all.firstOrNull { it.brush == value }
}

/** Colour <-> the engine's hex strings: the editor kit's [EditorHex] under Photos' name. */
typealias ImagesHex = EditorHex

// Photos' names for the editor kit's controls (com.usesenko.app.ui.editor), with Photos' test tags.

/** A labelled slider: the name leading and its value trailing, the track at a 48dp touch height. */
@Composable
fun ImagesSliderRow(label: String, value: Float, range: ClosedFloatingPointRange<Float>, valueText: String, onChange: (Float) -> Unit) =
    EditorSliderRow(label, value, range, valueText, onChange)

/** [ImagesSliderRow] plus a release callback, for sliders that commit when the drag ends. */
@Composable
internal fun ImagesSliderRowCore(
    label: String, value: Float, range: ClosedFloatingPointRange<Float>, valueText: String,
    onChange: (Float) -> Unit, onChangeFinished: (() -> Unit)?, modifier: Modifier = Modifier,
) = EditorSliderRow(label, value, range, valueText, onChange, onChangeFinished, modifier)

/** The kit's colour row with Photos' tags (`images.color.*`, `images.eyedropper`). iOS twin: ImagesSwatchRow. */
@Composable
fun ImagesColorRow(color: Color, allowsAlpha: Boolean, sampling: Boolean? = null, onSampling: (Boolean) -> Unit = {}, onColor: (Color) -> Unit) =
    EditorColorRow(color, allowsAlpha, sampling, onSampling, tagPrefix = "images", onColor = onColor)

/** The panel's title row with the tool's icon (`images.panel.header`, close `images.panel.close`). */
@Composable
fun ImagesPanelHeader(toolId: String?, title: String, onClose: () -> Unit) =
    EditorPanelHeader(toolId?.let { toolIcon(it) }, title, headerTag = "images.panel.header", closeTag = "images.panel.close", onClose = onClose)

/** A panel action: icon and label, 48dp tall. Destructive actions take the error colour. */
@Composable
fun ImagesTextAction(label: String, icon: ImageVector, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, destructive: Boolean = false,
                     singleLine: Boolean = false, spoken: String? = null) =
    EditorTextAction(label, icon, onClick, modifier, enabled, destructive, singleLine, spoken)

/** The one commit action of a panel. */
@Composable
fun ImagesPrimaryAction(label: String, icon: ImageVector, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) =
    EditorPrimaryAction(label, icon, onClick, modifier, enabled)

/**
 * A field's unit at the end of its box ("px", "°"), in `footnote` `secondary`: the old fields' suffix. The field gives
 * a trailing slot no end inset (it expects an icon button), so the unit keeps the field's own inset from the edge.
 */
internal fun imagesUnit(unit: String): @Composable () -> Unit = {
    androidx.compose.material3.Text(unit, Modifier.padding(end = com.usesenko.app.ui.theme.SenkoControl.Field.paddingHorizontal),
        style = com.usesenko.app.ui.theme.SenkoType.footnote, color = androidx.compose.material3.MaterialTheme.colorScheme.onSurfaceVariant)
}
