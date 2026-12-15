package com.usesenko.app.ui.editor

import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Colorize
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import com.usesenko.app.ui.theme.SenkoIconSize

// The Senko editors' shared controls (Photos, Videos), lifted from the Photos kit. Test tags are always passed in by the
// caller (`images.*`, `videos.*`), so no editor's ids leak into another. iOS twin: Views/EditorKit/EditorControls.swift.

/** Colour <-> the engines' hex strings. Alpha is appended only when asked for ("#rrggbbaa"). */
object EditorHex {
    fun format(color: Color, alpha: Boolean): String {
        fun part(value: Float) = "%02x".format((value.coerceIn(0f, 1f) * 255f).roundToInt())
        return "#" + part(color.red) + part(color.green) + part(color.blue) + if (alpha) part(color.alpha) else ""
    }
    // style: exception (Document and canvas content: the engines' colour value when a hex string does not parse)
    fun parse(hex: String, fallback: Color = Color.Black): Color {
        val digits = hex.trim().removePrefix("#")
        if (digits.length != 6 && digits.length != 8) return fallback
        val value = digits.toLongOrNull(16) ?: return fallback
        val rgb = if (digits.length == 6) value else value shr 8
        val alpha = if (digits.length == 8) (value and 0xFF) / 255f else 1f
        return Color(((rgb shr 16) and 0xFF).toInt(), ((rgb shr 8) and 0xFF).toInt(), (rgb and 0xFF).toInt(), (alpha * 255f).roundToInt())
    }
    /** Hue 0..360, saturation and value 0..1. */
    fun hsv(color: Color): Triple<Float, Float, Float> {
        val high = max(color.red, max(color.green, color.blue)); val low = min(color.red, min(color.green, color.blue))
        val delta = high - low
        val hue = when {
            delta == 0f -> 0f
            high == color.red -> 60f * (((color.green - color.blue) / delta) % 6f)
            high == color.green -> 60f * ((color.blue - color.red) / delta + 2f)
            else -> 60f * ((color.red - color.green) / delta + 4f)
        }
        return Triple(if (hue < 0f) hue + 360f else hue, if (high == 0f) 0f else delta / high, high)
    }
    fun fromHsv(hue: Float, saturation: Float, value: Float, alpha: Float = 1f): Color {
        val h = ((hue % 360f) + 360f) % 360f / 60f
        val c = value * saturation
        val x = c * (1f - abs(h % 2f - 1f))
        val m = value - c
        val (r, g, b) = when (floor(h).toInt()) {
            0 -> Triple(c, x, 0f); 1 -> Triple(x, c, 0f); 2 -> Triple(0f, c, x)
            3 -> Triple(0f, x, c); 4 -> Triple(x, 0f, c); else -> Triple(c, 0f, x)
        }
        return Color(r + m, g + m, b + m, alpha)
    }
}

/** The swatches every colour row offers, before Custom…. */
internal data class EditorSwatch(val id: String, @StringRes val name: Int, val color: Color)
internal val editorSwatches = listOf(
    // style: exception (Document and canvas content: a colour painted onto the canvas)
    EditorSwatch("white", R.string.editor_color_white, Color(0xFFFFFFFF)),
    // style: exception (Document and canvas content: a colour painted onto the canvas)
    EditorSwatch("black", R.string.editor_color_black, Color(0xFF000000)),
    // style: exception (Document and canvas content: a colour painted onto the canvas)
    EditorSwatch("ember", R.string.editor_color_ember, Color(0xFFAF451F)),
    // style: exception (Document and canvas content: a colour painted onto the canvas)
    EditorSwatch("slate", R.string.editor_color_slate, Color(0xFF3E5566)),
)

/**
 * A labelled slider: the name leading and its value trailing, the track at a 48dp touch height. [onChangeFinished]: for
 * sliders that commit when the drag ends. Drawn by [SenkoSliderRow] (Senko Style 1.0).
 */
@Composable
fun EditorSliderRow(
    label: String, value: Float, range: ClosedFloatingPointRange<Float>, valueText: String,
    onChange: (Float) -> Unit, onChangeFinished: (() -> Unit)? = null, modifier: Modifier = Modifier,
) {
    SenkoSliderRow(label, value, onChange, range, valueText, onValueChangeFinished = onChangeFinished ?: {}, modifier = modifier)
}

/**
 * White, Black, Ember, Slate, then the eyedropper (when [sampling] is given: on arms the preview so its next tap picks
 * the colour there; tapping it again cancels), then Custom… (a hue/saturation/brightness dialog; there is no hex field).
 * Tags: `$tagPrefix.color.<swatch>`, `$tagPrefix.eyedropper`, `$tagPrefix.color.custom`, `$tagPrefix.color.apply`.
 * iOS twin: EditorSwatchRow.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun EditorColorRow(color: Color, allowsAlpha: Boolean, sampling: Boolean? = null, onSampling: (Boolean) -> Unit = {}, tagPrefix: String, onColor: (Color) -> Unit) {
    var custom by remember { mutableStateOf(false) }
    val ring = MaterialTheme.colorScheme.primary
    val matching = editorSwatches.firstOrNull { it.color.copy(alpha = 1f) == color.copy(alpha = 1f) && (!allowsAlpha || color.alpha == 1f) }
    // Wraps rather than scrolls: in a narrow panel (Fold, tablets) Custom… moves to the next line instead of
    // being cut at the edge.
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(4.dp), itemVerticalAlignment = Alignment.CenterVertically) {
        editorSwatches.forEach { swatch ->
            val name = stringResource(swatch.name)
            val on = matching == swatch
            Box(Modifier.size(48.dp).clickable(role = Role.RadioButton) { onColor(swatch.color.copy(alpha = if (allowsAlpha) color.alpha else 1f)) }
                .semantics { contentDescription = name; selected = on }.testTag("$tagPrefix.color.${swatch.id}"), contentAlignment = Alignment.Center) {
                Box(Modifier.size(36.dp).clip(CircleShape).background(swatch.color).border(if (on) 3.dp else 1.dp, if (on) ring else MaterialTheme.colorScheme.outlineVariant, CircleShape))
            }
        }
        if (sampling != null) {
            val name = stringResource(R.string.editor_eyedropper)
            val armed = stringResource(R.string.office_toggle_on)
            SenkoIconButton(Icons.Outlined.Colorize, name, { onSampling(!sampling) }, selected = sampling,
                tone = if (sampling) SenkoIconTone.Ember else SenkoIconTone.Muted,
                modifier = Modifier.testTag("$tagPrefix.eyedropper").semantics { if (sampling) stateDescription = armed })
        }
        val customName = stringResource(R.string.editor_color_custom)
        val on = matching == null
        SenkoChip(customName, Icons.Outlined.Palette, selected = on, onClick = { custom = true }, modifier = Modifier.testTag("$tagPrefix.color.custom"))
    }
    // Custom…: hue, saturation, brightness (and opacity when [allowsAlpha]) over a preview.
    if (custom) {
        val start = remember { EditorHex.hsv(color) }
        var hue by remember { mutableFloatStateOf(start.first) }
        var saturation by remember { mutableFloatStateOf(start.second) }
        var brightness by remember { mutableFloatStateOf(start.third) }
        var alpha by remember { mutableFloatStateOf(color.alpha) }
        val current = EditorHex.fromHsv(hue, saturation, brightness, if (allowsAlpha) alpha else 1f)
        val preview = RoundedCornerShape(SenkoRadius.md)
        SenkoDialog(
            title = stringResource(R.string.editor_color_dialog_title),
            text = null,
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.editor_cancel), Icons.Outlined.Close, onClick = { custom = false }),
                SenkoDialogAction(stringResource(R.string.editor_apply), Icons.Outlined.Check, SenkoActionKind.Primary, tag = "$tagPrefix.color.apply") {
                    custom = false
                    onColor(current)
                },
            ),
            onDismiss = { custom = false },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                Box(Modifier.fillMaxWidth().height(40.dp).clip(preview).background(current).border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, preview))
                EditorSliderRow(stringResource(R.string.editor_hue), hue, 0f..360f, "${hue.roundToInt()}°", { hue = it })
                EditorSliderRow(stringResource(R.string.editor_saturation), saturation, 0f..1f, "${(saturation * 100).roundToInt()}%", { saturation = it })
                EditorSliderRow(stringResource(R.string.editor_brightness), brightness, 0f..1f, "${(brightness * 100).roundToInt()}%", { brightness = it })
                if (allowsAlpha) EditorSliderRow(stringResource(R.string.editor_opacity), alpha, 0f..1f, "${(alpha * 100).roundToInt()}%", { alpha = it })
            }
        }
    }
}

/**
 * The panel's title row: the tool's [icon] (ember), its name as a heading, and a 48dp control that closes the panel.
 * Tags: [headerTag] on the row, [closeTag] on the close control.
 */
@Composable
fun EditorPanelHeader(icon: ImageVector?, title: String, headerTag: String, closeTag: String, onClose: () -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).testTag(headerTag), verticalAlignment = Alignment.CenterVertically) {
        if (icon != null) { Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary); Spacer(Modifier.width(8.dp)) }
        Text(title, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleMedium, maxLines = 1)
        SenkoIconButton(Icons.Outlined.KeyboardArrowDown, stringResource(R.string.editor_close_panel), onClose, selected = null,
            modifier = Modifier.testTag(closeTag))
    }
}

/**
 * A panel action: the secondary capsule of [SenkoActionButton] (Senko Style 1.0), 48dp tall; destructive actions take
 * its destructive kind. [spoken]: what TalkBack reads instead of the shown label (a shortened label's full words).
 * [singleLine] is kept for its callers: the capsule's label wraps and the button grows rather than cutting a word.
 */
@Composable
fun EditorTextAction(label: String, icon: ImageVector, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, destructive: Boolean = false,
                     singleLine: Boolean = false, spoken: String? = null) {
    val kind = if (destructive) SenkoActionKind.Destructive else SenkoActionKind.Secondary
    val click = onClick
    if (spoken == null) {
        SenkoActionButton(label, icon, onClick, kind, enabled = enabled, modifier = modifier, singleLine = singleLine)
        return
    }
    // One button node that reads [spoken]; the shown label is not read as well.
    Box(modifier.clearAndSetSemantics {
        contentDescription = spoken
        role = Role.Button
        if (!enabled) disabled()
        this.onClick(label = null, action = { if (enabled) click(); enabled })
    }) {
        SenkoActionButton(label, icon, onClick, kind, enabled = enabled, singleLine = singleLine)
    }
}

/** The one commit action of a panel: the primary capsule of [SenkoActionButton], across the panel's width. */
@Composable
fun EditorPrimaryAction(label: String, icon: ImageVector, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    SenkoActionButton(label, icon, onClick, SenkoActionKind.Primary, enabled = enabled, fillWidth = true, modifier = modifier.fillMaxWidth())
}

/**
 * The header's trailing capsule (Undo · Redo · Ask · Share · ⋯), as iOS draws it: one surface pill (radius 24) holding
 * the 48dp buttons side by side, [EditorHeaderRules.CAPSULE_INSET_DP] inside each end. Its width is
 * [EditorHeaderRules.trailingWidth]; the header rules count it.
 */
@Composable
fun EditorHeaderCapsule(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    Row(modifier.clip(RoundedCornerShape(SenkoRadius.xl)).background(MaterialTheme.colorScheme.surfaceContainerHigh)
        .padding(horizontal = EditorHeaderRules.CAPSULE_INSET_DP.dp), verticalAlignment = Alignment.CenterVertically, content = content)
}

/** A banner's progress: a fraction (0–1), or running with no measure yet. */
sealed interface EditorBannerProgress {
    data class Fraction(val value: Float) : EditorBannerProgress
    data object Running : EditorBannerProgress
}

/** The banner's width rules (iOS twin: EditorBanner.showsProgress). */
object EditorBannerRules {
    /** Under this card width the 64 dp bar goes (the [detail] percentage already says how far), so the text keeps its room. */
    const val PROGRESS_MIN_WIDTH_DP = 260f
    fun showsProgress(widthDp: Float) = widthDp >= PROGRESS_MIN_WIDTH_DP
}
