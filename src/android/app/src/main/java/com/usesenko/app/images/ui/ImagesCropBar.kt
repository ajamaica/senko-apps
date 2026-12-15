package com.usesenko.app.images.ui

import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCircleTone
import com.usesenko.app.ui.components.SenkoSliderRow
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.RotateRight
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.images.ImagesCrop
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.cropCanApply
import kotlin.math.roundToInt
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * Crop's context bar: the Straighten slider (−45…45°) and the frame's ✕ (Esc) and ✓ (Enter). ✓ is disabled while the frame
 * is the whole canvas at 0° or empty. The aspect presets live in the canvas toolbar ([ImagesCanvasTools]). Compact layouts
 * show it as one row above the tool strip; wide layouts put it in the panel, with a hint. iOS twin: ImagesCropBar.swift (same ids).
 */
@Composable
internal fun ImagesCropBar(state: ImagesState, model: ImagesModel, compact: Boolean) {
    val angle = state.crop?.angle ?: 0.0
    Column(Modifier.fillMaxWidth().testTag("images.crop.bar")
        .then(if (compact) Modifier.background(MaterialTheme.colorScheme.surface).padding(start = 16.dp, end = 8.dp) else Modifier)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Outlined.RotateRight, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary)
            ImagesStraightenSlider(angle, { model.setCropAngle(it) }, Modifier.weight(1f).testTag("images.crop.straighten"), enabled = !state.busy)
            SenkoCircleButton(Icons.Outlined.Close, stringResource(R.string.images_crop_cancel), model::cancelCrop, Modifier.testTag("images.crop.cancel"), enabled = !state.busy)
            SenkoCircleButton(Icons.Outlined.Check, stringResource(R.string.images_crop_apply), { model.applyCrop(state.identity) }, Modifier.testTag("images.crop.apply"),
                enabled = state.cropCanApply(), tone = SenkoCircleTone.EmberDisc)
        }
        if (!compact) Text(stringResource(R.string.images_crop_hint), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** The value as the slider shows it ("x.x°"). */
@Composable
internal fun straightenText(angle: Double): String = stringResource(R.string.images_crop_degrees, angle)

/**
 * Straighten's −45…45° slider: the Style slider's centred form (a tick at 0°, the fill from the centre toward the value,
 * left to right in both directions), in 0.1° steps, the value read out as "x.x°". iOS twin: ImagesStraightenSlider.
 */
@Composable
// style: exception (Style composition: the centred SenkoSliderRow with Straighten's range, snap and readout; draws no control look of its own)
internal fun ImagesStraightenSlider(value: Double, onChange: (Double) -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val range = ImagesCrop.MAX_ANGLE.toFloat()
    SenkoSliderRow(stringResource(R.string.images_crop_straighten), value.toFloat(), { onChange(it.toDouble()) }, -range..range, straightenText(value),
        origin = 0f, snap = { v -> ((v.coerceIn(-range, range)) * 10).roundToInt() / 10f }, enabled = enabled, modifier = modifier)
}
