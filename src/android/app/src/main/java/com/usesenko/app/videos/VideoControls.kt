package com.usesenko.app.videos

import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Crop
import androidx.compose.material.icons.outlined.FilterVintage
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.Category
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.Sync
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material.icons.outlined.Timeline
import androidx.compose.material.icons.outlined.Tonality
import androidx.compose.material.icons.outlined.TrackChanges
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.outlined.AddCircleOutline
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material.icons.outlined.Remove
import androidx.compose.material.icons.outlined.UnfoldMore
import androidx.compose.material.icons.outlined.VerticalAlignBottom
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.editor.EditorColorRow
import com.usesenko.app.ui.editor.EditorHex
import com.usesenko.app.ui.editor.EditorTextAction
import com.usesenko.app.ui.editor.EditorTip
import com.usesenko.app.ui.editor.editorSwatches
import org.json.JSONArray
import org.json.JSONObject
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToLong
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuCheck
import com.usesenko.app.ui.theme.SenkoIconSize

// The Videos forms' control language (spec §4.5), on the editors' kit (ui/editor/EditorControls.kt): slider rows for
// continuous values, Office swatches with the eyedropper and Custom… for colors, toggles, one menu style, and timecode
// fields with frame steppers for exact frames. Test tags: `videos.form.<command>.<param>`. iOS twin:
// src/ios/Videos/UI/VideoControls.swift.

/** Values as the slider rows show them: the number in the person's locale, then its unit. */
object VideoValueFormat {
    /** Decimals follow the step: whole steps show whole numbers, 0.5 and 0.1 one decimal, finer steps two. */
    fun decimals(step: Double?): Int = when {
        step == null || step <= 0 -> 1
        step >= 1 -> 0
        step >= 0.1 -> 1
        else -> 2
    }

    /** The number alone (`-6.5`, `1,5` in a comma locale), no grouping. */
    fun number(value: Double, step: Double?, locale: Locale = Locale.getDefault()): String {
        val digits = decimals(step)
        val format = DecimalFormat(if (digits == 0) "0" else "0." + "0".repeat(digits), DecimalFormatSymbols.getInstance(locale))
        format.isGroupingUsed = false
        // −0 reads 0.
        val shown = format.format(if (value == 0.0) 0.0 else value)
        return if (shown.matches(Regex("-0([.,]0*)?"))) shown.removePrefix("-") else shown
    }

    /** `-6.5 dB`, `5.0 s`, `72 px`, `50%`, `90°`, `2×`. */
    fun text(value: Double, step: Double?, unit: String?, locale: Locale = Locale.getDefault()): String {
        val number = number(value, step, locale)
        if (unit.isNullOrEmpty()) return number
        return if (unit in listOf("%", "°", "×")) number + unit else number + " " + unit
    }

    /** The value on the step's grid, inside the range. */
    fun snapped(value: Double, range: ClosedFloatingPointRange<Double>, step: Double?): Double {
        var next = value.coerceIn(range.start, range.endInclusive)
        if (step != null && step > 0) next = ((next / step).roundToLong() * step).coerceIn(range.start, range.endInclusive)
        // Kill float noise (0.30000000000000004) so equal values compare equal.
        return if (step != null && step > 0) "%.6f".format(Locale.ROOT, next).toDouble() else next
    }

    /** The number at the start of typed text (`-12.5`, `−3`, `250 %`, `1,5` in a comma locale); null when there is none. */
    fun parse(raw: String, locale: Locale = Locale.getDefault()): Double? {
        var text = raw.trim().replace('−', '-')
        val separator = DecimalFormatSymbols.getInstance(locale).decimalSeparator
        if (separator != '.') text = text.replace(separator, '.')
        val match = Regex("^[+-]?([0-9]+(\\.[0-9]*)?|\\.[0-9]+)").find(text) ?: return null
        return match.value.toDoubleOrNull()?.takeIf { it.isFinite() }
    }

    /** Pan: `Center`, `30 L`, `30 R` ([center], [left] and [right] are the localized words). */
    fun pan(value: Double, center: String = "Center", left: (Int) -> String = { "$it L" }, right: (Int) -> String = { "$it R" }): String { // l10n-ok: JVM-test defaults; the form passes resources
        val amount = abs(value).let { Math.round(it).toInt() }
        if (amount == 0) return center
        return if (value < 0) left(amount) else right(amount)
    }
}

/**
 * A slider's behaviour, apart from drawing it: the track is [range] widened to include the current value (a 250 % scale
 * shows on a 0…250 track), clamped to [limit] (the hard range; the slider's own when null). A typed value lands within
 * the limit, on the step's grid; leaving the field with the text it showed writes nothing (so it never enables Apply).
 */
data class VideoSliderModel(val range: ClosedFloatingPointRange<Double>, val step: Double?, val limit: ClosedFloatingPointRange<Double>? = null) {
    val bounds: ClosedFloatingPointRange<Double> get() = limit ?: range
    fun track(value: Double): ClosedFloatingPointRange<Double> {
        val current = value.coerceIn(bounds.start, bounds.endInclusive)
        return min(range.start, current)..max(range.endInclusive, current)
    }
    /** What a drag to [raw] on [track] sets. */
    fun dragged(raw: Double, track: ClosedFloatingPointRange<Double>): Double = VideoValueFormat.snapped(raw, track, step)
    /** The value [typed] commits, or null for no write (the text it showed, not a number, or the same value). */
    fun commit(typed: String, shown: String, current: Double, locale: Locale = Locale.getDefault()): Double? {
        if (typed.trim() == shown.trim()) return null
        val number = VideoValueFormat.parse(typed, locale) ?: return null
        val next = VideoValueFormat.snapped(number, bounds, step)
        return if (next == current) null else next
    }
    /**
     * As [commit], for text still being typed: null too while it ends in a decimal separator (`33.` is on its way to
     * `33.5`). Both `.` and `,` count, whatever the locale, because a keyboard may offer either.
     */
    fun typingCommit(typed: String, shown: String, current: Double, locale: Locale = Locale.getDefault()): Double? {
        val separator = DecimalFormatSymbols.getInstance(locale).decimalSeparator
        val end = typed.trim().lastOrNull()
        if (end == separator || end == '.' || end == ',') return null
        return commit(typed, shown, current, locale)
    }
}

/**
 * When a slider writes its value ([VideoSliderControl]'s `onCommit`): the changes during a drag are held, and the release
 * writes the last one if the drag moved it. iOS twin: `VideoReleaseGate` (VideoControls.swift).
 */
class VideoReleaseGate {
    private var start: Double? = null
    private var last: Double? = null
    val dragging: Boolean get() = start != null
    /** A drag starts at [value] (later calls in the same drag keep the first). */
    fun began(value: Double) { if (start == null) { start = value; last = value } }
    /** The thumb moved to [value]. */
    fun changed(value: Double) { if (start != null) last = value }
    /** The drag ended: the value to write, null when it ends where it began. */
    fun ended(): Double? {
        val from = start
        val to = last
        start = null; last = null
        return if (from == null || to == null || from == to) null else to
    }
}

/** Colors as the engine stores them: `#RRGGBB` (color clips, titles) or `[r, g, b, a]` in 0…1 (effect parameters). */
object VideoColor {
    /** Senko's ember: the one default for new color clips and titles (the adapter's `EMBER` too). */
    const val DEFAULT_HEX = "#AA421D"
    fun color(hex: String?): Color = EditorHex.parse(hex.orEmpty(), EditorHex.parse(DEFAULT_HEX))
    fun hex(color: Color): String = EditorHex.format(color, false).uppercase()
    fun color(rgba: JSONArray?): Color {
        // style: exception (Document and canvas content: an effect parameter's colour value (white when the engine sends none), not chrome)
        if (rgba == null || rgba.length() < 3) return Color.White
        fun c(i: Int) = rgba.optDouble(i, 1.0).toFloat().coerceIn(0f, 1f)
        return Color(c(0), c(1), c(2), if (rgba.length() > 3) c(3) else 1f)
    }
    fun rgba(color: Color): JSONArray = JSONArray(listOf(color.red, color.green, color.blue, color.alpha).map { Math.round(it * 10_000.0) / 10_000.0 })
    /** Whether [color] is one of the Office swatches (the ring marks it). */
    fun isStandard(color: Color): Boolean = editorSwatches.any { hex(it.color) == hex(color) }
}

/** Exact frames as timecode: `HH:MM:SS:FF` (the rate's nominal frames per second), a leading sign for signed values. */
object VideoTimecode {
    fun text(frames: Long, fps: Long, signed: Boolean = false): String {
        val rate = max(1, fps); val total = abs(frames)
        val seconds = total / rate
        val body = "%02d:%02d:%02d:%02d".format(Locale.ROOT, seconds / 3600, seconds / 60 % 60, seconds % 60, total % rate)
        return if (frames < 0) "−$body" else if (signed) "+$body" else body
    }

    /** `HH:MM:SS:FF`, `MM:SS:FF`, `SS:FF` or a plain frame count, with an optional sign; null when it isn't one. */
    fun frames(raw: String, fps: Long): Long? {
        var text = raw.trim().replace('−', '-')
        var sign = 1L
        if (text.startsWith("-")) { sign = -1; text = text.drop(1) } else if (text.startsWith("+")) text = text.drop(1)
        val parts = text.split(":").map { if (it.isNotEmpty() && it.all(Char::isDigit)) it.toLongOrNull() else null }
        if (parts.isEmpty() || parts.size > 4 || parts.any { it == null }) return null
        val values = parts.map { it!! }
        if (values.size == 1) return sign * values[0]
        val rate = max(1, fps)
        val weights = listOf(1L, rate, rate * 60, rate * 3600).take(values.size).reversed()
        var total = 0L
        for ((value, weight) in values.zip(weights)) {
            val product = try { Math.multiplyExact(value, weight) } catch (_: ArithmeticException) { return null }
            total = try { Math.addExact(total, product) } catch (_: ArithmeticException) { return null }
        }
        return sign * total
    }
}

/** The mixer menus' choices (command-labels.json `choicesFrom`). */
object VideoMixerChoices {
    /** `mixer.strips`: every strip, value its ref (A1, S1, Mix), label its name (the ref when the name is empty). */
    fun strips(strips: List<JSONObject>): List<Pair<String, String>> =
        strips.map { it.optString("ref") to it.optString("name").ifEmpty { it.optString("ref") } }
    /** Output: Mix, then `mixer.submixes` (strips of kind submix) other than the strip being edited. */
    fun outputs(strips: List<JSONObject>, editing: String, mix: String = "Mix"): List<Pair<String, String>> = // l10n-ok: a JVM-test default
        listOf("Mix" to mix) + strips.filter { it.optString("kind") == "submix" && it.optString("ref") != editing } // l10n-ok: the engine value
            .map { it.optString("ref") to it.optString("name").ifEmpty { it.optString("ref") } }
}

/** How an effect parameter is edited, from the engine's `paramInfo` (type, min, max, softMin, softMax, decimals, unit, options). */
sealed class VideoEffectControl {
    /** [range]: the slider's (FilmCraft's soft range); [limit]: what a typed value may reach (the hard range). */
    data class Slider(val range: ClosedFloatingPointRange<Double>, val step: Double, val unit: String?, val limit: ClosedFloatingPointRange<Double>) : VideoEffectControl()
    data object Toggle : VideoEffectControl()
    data class Menu(val options: List<String>) : VideoEffectControl()
    data object Swatch : VideoEffectControl()
    /** X and Y sliders bounded by the frame (on-preview handles come in V3). */
    data object Point : VideoEffectControl()
    /** X and Y offsets in −1…1 (a color wheel). */
    data object Wheel : VideoEffectControl()
    /** Curve control points: X and Y in 0…1 per point. */
    data object Curve : VideoEffectControl()
    data object Words : VideoEffectControl()
    /** A mask path: edited in All editing commands. */
    data object Path : VideoEffectControl()

    companion object {
        fun control(info: JSONObject): VideoEffectControl = when (info.optString("type")) {
            "float" -> {
                fun number(key: String): Double? = if (info.isNull(key) || !info.has(key)) null else info.optDouble(key).takeIf { it.isFinite() }
                val low = number("min") ?: 0.0
                val high = number("max") ?: max(low + 1, 100.0)
                val limit = low..max(low + 0.001, high)
                // The slider runs over the soft range when the engine sends one (Scale 0…100 of 0…10 000).
                val softLow = number("softMin")?.coerceIn(limit.start, limit.endInclusive) ?: limit.start
                val softHigh = number("softMax")?.coerceIn(softLow, limit.endInclusive) ?: limit.endInclusive
                val range = softLow..max(softLow + 0.001, softHigh)
                val step = if (info.has("decimals") && !info.isNull("decimals")) 10.0.pow(-min(4, info.optInt("decimals")).toDouble()) else step(range)
                Slider(range, step, info.optString("unit").ifEmpty { null }, limit)
            }
            "angle" -> Slider(-180.0..180.0, 1.0, "°", -36_000.0..36_000.0)
            "bool" -> Toggle
            "choice" -> Menu(info.optJSONArray("options").let { options -> (0 until (options?.length() ?: 0)).map { options!!.optString(it) } })
            "color" -> Swatch
            "point" -> Point
            "wheel" -> Wheel
            "curve" -> Curve
            "path" -> Path
            else -> Words
        }

        /** A step that gives the track about a thousand stops or fewer: 0.01 up to a span of 2, 0.1 up to 20, else 1. */
        fun step(range: ClosedFloatingPointRange<Double>): Double {
            val span = range.endInclusive - range.start
            return if (span <= 2) 0.01 else if (span <= 20) 0.1 else 1.0
        }
    }
}

// MARK: - Controls

/** A label in the forms' type: body, ink. */
@Composable private fun RowLabel(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)

/**
 * The one menu style: the label leading, the current choice in ember with an up-down chevron trailing; the menu checks
 * the choice. The whole 48dp row opens it. When the label and the choice don't fit side by side whole (German
 * "Verfolgung" · "Position, Skalierung und Drehung"), the choice moves under the label on up to two lines: the label never
 * breaks mid-word and the choice is never cut to one line. iOS twin: VideoMenuRow's ViewThatFits.
 */
/** The glyph a menu row shows before its label, picked from the row's stable tag, so no row reads as bare text. iOS twin: `VideoMenuRow.symbol`. */
internal fun videoMenuIcon(tag: String): androidx.compose.ui.graphics.vector.ImageVector = when {
    tag.endsWith("frameRate") || tag.endsWith(".fps") -> Icons.Outlined.Speed
    tag.endsWith("workingSpace") -> Icons.Outlined.Palette
    tag.endsWith("speech.language") -> Icons.Outlined.Language
    tag.endsWith("scopes.kind") -> Icons.Outlined.BarChart
    tag.endsWith("keyframes.effect") || tag.endsWith("setParam.effect") -> Icons.Outlined.FilterVintage
    tag.endsWith("keyframes.interpolation") -> Icons.Outlined.Timeline
    tag.endsWith("multicam.method") -> Icons.Outlined.Sync
    tag.endsWith("multicam.audio") || tag.endsWith("setStrip.output") -> Icons.AutoMirrored.Outlined.VolumeUp
    tag.endsWith("tracking.direction") || tag.endsWith("trim.edge") -> Icons.Outlined.SwapHoriz
    tag.endsWith("tracking.method") || tag.endsWith("trackMethod") -> Icons.Outlined.TrackChanges
    tag.endsWith("trim.mode") -> Icons.Outlined.Crop
    tag.endsWith("masks.add.shape") || tag.endsWith("masks.set.mask") -> Icons.Outlined.Category
    tag.endsWith("masks.set.mode") -> Icons.Outlined.Tonality
    tag.endsWith("setStrip.strip") || tag.endsWith("setStrip.mode") -> Icons.Outlined.GraphicEq
    tag.endsWith("title.font") -> Icons.Outlined.TextFields
    tag.endsWith("title.style") -> Icons.Outlined.FormatBold
    else -> Icons.Outlined.Tune
}

@Composable
fun VideoMenuRow(title: String, options: List<Pair<String, String>>, selection: String, tag: String, enabled: Boolean = true, onSelect: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    val current = options.firstOrNull { it.first == selection }?.second ?: selection
    val accent = if (enabled) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant.copy(alpha = .38f)
    val labelStyle = MaterialTheme.typography.bodyMedium
    val valueStyle = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium)
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    val density = androidx.compose.ui.platform.LocalDensity.current
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val labelDp = remember(title, labelStyle, density) { with(density) { measurer.measure(title, labelStyle).size.width.toDp().value } }
        val valueDp = remember(current, valueStyle, density) { with(density) { measurer.measure(current, valueStyle).size.width.toDp().value } }
        val stacked = VideoMenuLayout.stacks(labelDp + 28f, valueDp, maxWidth.value) // 20dp glyph + 8dp gap before the label
        val glyph = videoMenuIcon(tag)
        val row = Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(enabled = enabled, role = Role.DropdownList) { open = true }
            .semantics { contentDescription = title; stateDescription = current }.testTag(tag)
        if (!stacked) Row(row, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(glyph, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(title, Modifier.weight(1f), style = labelStyle, color = MaterialTheme.colorScheme.onSurface, maxLines = 1, softWrap = false)
            Text(current, color = accent, style = valueStyle, maxLines = 1, softWrap = false)
            Icon(Icons.Outlined.UnfoldMore, null, Modifier.size(SenkoIconSize.inline), tint = accent)
        }
        else Column(row.padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Icon(glyph, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(title, style = labelStyle, color = MaterialTheme.colorScheme.onSurface)
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(current, Modifier.weight(1f, fill = false), color = accent, style = valueStyle, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Icon(Icons.Outlined.UnfoldMore, null, Modifier.size(SenkoIconSize.inline), tint = accent)
            }
        }
        SenkoMenu(open, { open = false }, Modifier.testTag("$tag.menu")) {
            options.forEach { (value, label) ->
                SenkoMenuItem(label, onClick = { open = false; if (value != selection) onSelect(value) },
                    modifier = Modifier.testTag("$tag.option.$value"), selected = value == selection, check = SenkoMenuCheck.Trailing)
            }
        }
    }
}

/** The menu row's fit rule, pure so it is unit-tested. */
object VideoMenuLayout {
    /** Whether a row [widthDp] wide stacks: the label, the choice, the chevron (16) and two 8dp gaps don't fit whole. */
    fun stacks(labelDp: Float, valueDp: Float, widthDp: Float): Boolean = labelDp + 8f + valueDp + 8f + 16f > widthDp
}

/** A switch row: the whole 48dp row toggles; the ember track. */
@Composable
fun VideoToggleRow(title: String, checked: Boolean, tag: String, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleableRow(checked, enabled, onChange).testTag(tag), verticalAlignment = Alignment.CenterVertically) {
        RowLabel(title, Modifier.weight(1f).padding(end = 12.dp))
        Switch(checked, onCheckedChange = null, enabled = enabled)
    }
}

private fun Modifier.toggleableRow(checked: Boolean, enabled: Boolean, onChange: (Boolean) -> Unit) =
    then(Modifier.toggleable(checked, enabled = enabled, role = Role.Switch, onValueChange = onChange))

/** The forms' text well: the Style field's well with no label of its own ([label] is what TalkBack reads); a monospaced
 *  well holds a timecode and reads left to right in every app language. */
@Composable
fun VideoTextWell(value: String, onValueChange: (String) -> Unit, tag: String, modifier: Modifier = Modifier, label: String, monospaced: Boolean = false,
                  center: Boolean = false, keyboard: KeyboardOptions = KeyboardOptions.Default, onDone: (() -> Unit)? = null) {
    SenkoField(label, value, onValueChange, showsLabel = false,
        textStyle = SenkoType.headlinePlain.copy(fontFamily = if (monospaced) FontFamily.Monospace else null, textAlign = if (center) TextAlign.Center else TextAlign.Start)
            .let { if (monospaced) it.leftToRight() else it },
        keyboardOptions = keyboard.copy(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { onDone?.invoke() }),
        testTag = tag, modifier = modifier)
}

/** A short text value (a title's text, a mask's name): the label over the well. */
@Composable
fun VideoTextRow(title: String, text: String, tag: String, onChange: (String) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        RowLabel(title)
        VideoTextWell(text, onChange, tag, Modifier.fillMaxWidth(), label = title)
    }
}

/**
 * A slider row over a number: label · value and unit, then the ember track, snapped to the step. The value is a field:
 * tap it to type an exact number, kept within [limit] (the hard range; the slider's own when null). The track covers
 * [range], widened to include a value outside it, and holds still while it is dragged or a value is being typed (the
 * thumb never jumps mid-edit; it moves when the field is left). [origin]: a bipolar value (pan) fills from there. Tags:
 * [tag] on the track, `[tag].value` on the field. [onDragging]: a drag starts (true) or ends (false, after its release's
 * [onCommit]).
 */
@Composable
fun VideoSliderControl(title: String, value: Double, range: ClosedFloatingPointRange<Double>, step: Double?, unit: String? = null, tag: String,
                       limit: ClosedFloatingPointRange<Double>? = null, format: ((Double) -> String)? = null, enabled: Boolean = true,
                       origin: Double? = null, onCommit: ((Double) -> Unit)? = null, onDragging: ((Boolean) -> Unit)? = null,
                       onPointer: ((Boolean) -> Unit)? = null, onChange: (Double) -> Unit) {
    val slider = VideoSliderModel(range, step, limit)
    // [onCommit]: the value is written once per change: on release (a drag), or when a typed value is left; never while
    // the thumb moves or per keystroke.
    val gate = remember { VideoReleaseGate() }
    var dragging by remember { mutableStateOf(false) }
    var typedAtFocus by remember { mutableStateOf<Double?>(null) }
    var typed by remember { mutableStateOf<Double?>(null) }
    fun shown(number: Double) = format?.invoke(number) ?: VideoValueFormat.text(number, step, unit)
    var focused by remember { mutableStateOf(false) }
    var typing by remember { mutableStateOf(shown(value)) }
    /** What the field showed when it took focus: leaving it with that text writes nothing. */
    var shownAtFocus by remember { mutableStateOf("") }
    LaunchedEffect(value, focused) { if (!focused) typing = shown(value) }
    /** The track while a drag runs: it never changes under the finger, so the value can't jump. */
    var frozen by remember { mutableStateOf<ClosedFloatingPointRange<Double>?>(null) }
    val track = frozen ?: slider.track(value)
    val focus = LocalFocusManager.current
    val current by rememberUpdatedState(value)
    // The form moves between the bottom panel and the inspector on a layout change: a field that loses the keyboard on the
    // way (its typing already written to the form) takes it back.
    val moves = VideoSliderMoves.current?.let { rememberVideoFieldFocus(it) }
    fun commit(typingNow: Boolean = false) {
        (if (typingNow) slider.typingCommit(typing, shownAtFocus, current) else slider.commit(typing, shownAtFocus, current))?.let { typed = it; onChange(it) }
    }
    val muted = MaterialTheme.colorScheme.onSurfaceVariant
    // The field is as wide as the widest text it shows (a BasicTextField's intrinsic width cut "100.0%" to its first
    // digit): the range's ends and the current value, measured per value rather than per keystroke, so it holds
    // still while typing.
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    val density = androidx.compose.ui.platform.LocalDensity.current
    val valueStyle = SenkoType.body.copy(fontFeatureSettings = "tnum")
    val widest = listOf(shown(track.start), shown(track.endInclusive), if (focused) shownAtFocus else shown(value))
    val fieldWidth = remember(widest, valueStyle, density) {
        with(density) { (widest.maxOf { measurer.measure(it, valueStyle).size.width }.toDp() + 8.dp).coerceIn(48.dp, 160.dp) }
    }
    val onDrag: (Float) -> Unit = { raw ->
        if (!dragging) { dragging = true; onDragging?.invoke(true) }
        val held = frozen ?: track.also { frozen = it }
        val next = slider.dragged(raw.toDouble(), held)
        if (onCommit != null) { gate.began(current); gate.changed(next) }
        if (next != current) onChange(next)
    }
    val onFinished: () -> Unit = {
        if (!focused) frozen = null
        gate.ended()?.let { onCommit?.invoke(it) }
        if (dragging) { dragging = false; onDragging?.invoke(false) }
    }
    val shownValue = value.coerceIn(track.start, track.endInclusive)
    // The latest watcher, so a caller whose lambda captures changing values is never left with the first one.
    val pointerWatch by rememberUpdatedState(onPointer)
    // The Style slider row: name and value in body (the forms' other rows), the ember track; [origin] fills from there,
    // physical left to right in every app language (pan).
    SenkoSliderRow(title, shownValue.toFloat(), onDrag, track.start.toFloat()..track.endInclusive.toFloat(), shown(value),
        onValueChangeFinished = onFinished, enabled = enabled, labelStyle = SenkoType.body,
        // [onPointer]: whether a finger is down anywhere on the row, seen before the slider takes it (the Clip list's drag
        // bookkeeping, VideoClipSliderState.pointer).
        modifier = Modifier.padding(top = SenkoSpace.s4).then(if (onPointer == null) Modifier else Modifier.pointerInput(Unit) {
            awaitPointerEventScope {
                while (true) pointerWatch?.invoke(awaitPointerEvent(PointerEventPass.Initial).changes.any { it.pressed })
            }
        }),
        fillFrom = origin?.toFloat(), sliderTag = tag, valueField = {
            // Typed text commits as it becomes a new number (so Apply sees it at once); unchanged text writes nothing.
            BasicTextField(typing, { typing = it; if (focused) commit(typingNow = true) }, singleLine = true, enabled = enabled,
                textStyle = valueStyle.copy(color = if (focused) MaterialTheme.colorScheme.onSurface else muted, textAlign = TextAlign.End),
                cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
                modifier = Modifier.width(fieldWidth).heightIn(min = 40.dp).then(if (moves != null) Modifier.focusRequester(moves.requester) else Modifier)
                    .onFocusChanged { state ->
                        if (state.isFocused && !focused) { typing = VideoValueFormat.number(current, step); shownAtFocus = typing; frozen = frozen ?: track; typedAtFocus = current; typed = null }
                        else if (!state.isFocused && focused) {
                            commit(); typing = shown(typed ?: current); frozen = null
                            typed?.let { final -> if (final != typedAtFocus) onCommit?.invoke(final) }
                            typed = null
                            moves?.lost {}
                        }
                        focused = state.isFocused
                    }
                    .semantics { contentDescription = title }.testTag("$tag.value"),
                decorationBox = { inner -> Box(Modifier.heightIn(min = 40.dp), contentAlignment = Alignment.CenterEnd) { inner() } })
        })
}

/**
 * A color: the label (and a chip for a color that isn't a swatch), then the Office swatches, the eyedropper (it arms the
 * monitor: the next tap on the paused preview picks the color there) and Custom…. No hex field. Tags: [tag] on the row,
 * `[tag].eyedropper`, `[tag].color.<swatch>`, `[tag].color.custom`.
 */
@Composable
fun VideoColorRow(title: String, color: Color, model: VideosModel, tag: String, onColor: (Color) -> Unit) {
    val pick by rememberUpdatedState(onColor)
    DisposableEffect(tag) { onDispose { if (model.samplingId == tag) model.endSampling() } }
    Column(Modifier.fillMaxWidth().padding(vertical = 4.dp).testTag(tag), verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(Modifier.fillMaxWidth().heightIn(min = 32.dp), verticalAlignment = Alignment.CenterVertically) {
            RowLabel(title, Modifier.weight(1f))
            if (!VideoColor.isStandard(color)) Box(Modifier.size(width = 28.dp, height = 20.dp).background(color, RoundedCornerShape(SenkoRadius.sm))
                .border(SenkoBorder.regular, MaterialTheme.colorScheme.outline, RoundedCornerShape(SenkoRadius.sm)))
        }
        EditorColorRow(color, allowsAlpha = false, sampling = model.samplingId == tag, onSampling = { on ->
            if (on) model.beginSampling(tag) { argb -> pick(Color(argb)) } else model.endSampling()
        }, tagPrefix = tag) { pick(it) }
    }
}

/**
 * An exact frame or time: the label, then a timecode field between a frame back and a frame forward, and (given the
 * playhead) Use playhead. Typing accepts `HH:MM:SS:FF`, shorter timecode or a frame count. Tags: [tag] on the field,
 * `[tag].previous`, `[tag].next`, `[tag].playhead`.
 */
@Composable
// style: exception (Style composition: composes SenkoCircleButton frame steps around a SenkoField well and the kit's Use playhead action; draws no control look of its own)
fun VideoTimecodeField(title: String, frames: Long, range: LongRange, fps: Long, tag: String, signed: Boolean = false, playhead: Long? = null, onChange: (Long) -> Unit) {
    fun shown(value: Long) = VideoTimecode.text(value, fps, signed)
    var text by remember { mutableStateOf(shown(frames)) }
    var focused by remember { mutableStateOf(false) }
    var shownAtFocus by remember { mutableStateOf("") }
    val current by rememberUpdatedState(frames)
    LaunchedEffect(frames, focused, fps) { if (!focused) text = shown(frames) }
    fun set(next: Long) { val clamped = next.coerceIn(range); if (clamped != current) onChange(clamped) }
    fun commit() {
        if (text.trim() != shownAtFocus.trim()) VideoTimecode.frames(text, fps)?.let(::set)
        text = shown(current)
    }
    val focus = LocalFocusManager.current
    Column(Modifier.fillMaxWidth().padding(vertical = SenkoSpace.s4), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
        RowLabel(title)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            val previous = stringResource(R.string.videos_previous_frame)
            EditorTip(previous) { tip ->
                SenkoCircleButton(Icons.Outlined.Remove, previous, { set(frames - 1) }, tip.testTag("$tag.previous"), enabled = frames - 1 in range)
            }
            VideoTextWell(text, { typed -> text = typed; if (focused && typed.trim() != shownAtFocus.trim()) VideoTimecode.frames(typed, fps)?.let(::set) }, tag, Modifier.weight(1f).onFocusChanged { state ->
                if (state.isFocused && !focused) shownAtFocus = text
                else if (!state.isFocused && focused) commit()
                focused = state.isFocused
            }, label = title, monospaced = true, center = true, keyboard = KeyboardOptions(keyboardType = KeyboardType.Number), onDone = { focus.clearFocus() })
            val next = stringResource(R.string.videos_next_frame)
            EditorTip(next) { tip ->
                SenkoCircleButton(Icons.Outlined.Add, next, { set(frames + 1) }, tip.testTag("$tag.next"), enabled = frames + 1 in range)
            }
        }
        if (playhead != null) EditorTextAction(stringResource(R.string.videos_form_use_playhead), Icons.Outlined.VerticalAlignBottom, { set(playhead) },
            Modifier.testTag("$tag.playhead"), enabled = playhead in range && playhead != frames)
    }
}

/** A validation note: the warning glyph and text in the error color. */
@Composable
fun VideoValidationNote(text: String) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(Icons.Outlined.Warning, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.error)
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
    }
}

// MARK: - Effect parameters

/**
 * One effect parameter's control. Choice values are option indices in the engine; the menu shows the option names.
 * Points are source pixels (FilmCraft authors effect points in full-resolution clip pixels); only Motion's Position
 * ([effect] "motion") is in sequence ([frame]) pixels. An unset (automatic) coordinate shows the centre; an offset (Move's
 * Offset From, Turbulence) runs either way from zero.
 */
@Composable
fun VideoEffectParamRow(info: JSONObject, value: Any?, frame: Pair<Double, Double>, source: Pair<Double, Double>?, model: VideosModel, tag: String,
                        effect: String = "", onChange: (Any?) -> Unit) {
    val title = videoEffectText(info.optString("label"), VideoEffectRole.LABEL)
    fun number(v: Any?) = (v as? Number)?.toDouble() ?: 0.0
    when (val control = VideoEffectControl.control(info)) {
        is VideoEffectControl.Slider -> VideoSliderControl(title, number(value), control.range, control.step, control.unit, tag, control.limit) { onChange(it) }
        VideoEffectControl.Toggle -> VideoToggleRow(title, value as? Boolean ?: false, tag) { onChange(it) }
        is VideoEffectControl.Menu -> VideoMenuRow(title, control.options.mapIndexed { index, option -> index.toString() to videoEffectText(option, VideoEffectRole.OPTION) },
            ((value as? Number)?.toInt() ?: 0).toString(), tag) { onChange(it.toLongOrNull() ?: 0L) }
        VideoEffectControl.Swatch -> VideoColorRow(title, VideoColor.color(value as? JSONArray), model, tag) { onChange(VideoColor.rgba(it)) }
        VideoEffectControl.Point -> {
            val space = if (effect == "motion" && info.optString("id") == "position") frame else source ?: frame
            val w = max(1.0, space.first)
            val h = max(1.0, space.second)
            if (VideoPreviewShapes.isOffsetPoint(info)) VideoAxes(title, value, listOf(-w..w, -h..h), listOf(0.0, 0.0), 1.0, "px", tag, onChange)
            else VideoAxes(title, value, listOf(0.0..w, 0.0..h), listOf(space.first / 2, space.second / 2), 1.0, "px", tag, onChange)
        }
        VideoEffectControl.Wheel -> VideoAxes(title, value, listOf(-1.0..1.0, -1.0..1.0), listOf(0.0, 0.0), 0.01, null, tag, onChange)
        VideoEffectControl.Curve -> VideoCurvePoints(title, value as? JSONArray ?: JSONArray(), tag, onChange)
        VideoEffectControl.Words -> VideoTextRow(title, (value as? String).orEmpty(), tag) { onChange(it) }
        VideoEffectControl.Path -> Row(Modifier.fillMaxWidth().heightIn(min = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            RowLabel(title, Modifier.weight(1f))
            Text(stringResource(R.string.videos_form_path_elsewhere), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
        }
    }
}

/** X and Y: one slider each. A coordinate the engine left automatic (null) shows [auto] until it is moved. */
@Composable
private fun VideoAxes(title: String, value: Any?, ranges: List<ClosedFloatingPointRange<Double>>, auto: List<Double>, step: Double, unit: String?, tag: String, onChange: (Any?) -> Unit) {
    val point = value as? JSONArray
    for (axis in 0..1) {
        val current = point?.opt(axis)?.takeIf { it is Number }?.let { (it as Number).toDouble() } ?: auto[axis]
        VideoSliderControl(stringResource(if (axis == 0) R.string.videos_form_axis_x else R.string.videos_form_axis_y, title), current, ranges[axis], step, unit, "$tag.${if (axis == 0) "x" else "y"}") { next ->
            val updated = JSONArray((0..1).map { i -> point?.opt(i)?.takeIf { it is Number } ?: auto[i] })
            updated.put(axis, next)
            onChange(updated)
        }
    }
}

/** A curve's control points, flat: input and output sliders per point, Remove point under each, Add point at the end. */
@Composable
private fun VideoCurvePoints(title: String, points: JSONArray, tag: String, onChange: (Any?) -> Unit) {
    Text(title, style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.Medium), modifier = Modifier.padding(top = 8.dp))
    for (index in 0 until points.length()) {
        val point = points.optJSONArray(index) ?: JSONArray()
        for (axis in 0..1) {
            VideoSliderControl(stringResource(if (axis == 0) R.string.videos_form_point_input else R.string.videos_form_point_output, index + 1),
                point.optDouble(axis, 0.0), 0.0..1.0, 0.01, null, "$tag.$index.${if (axis == 0) "x" else "y"}") { next ->
                val all = JSONArray(points.toString())
                val updated = JSONArray(listOf(point.optDouble(0, 0.0), point.optDouble(1, 0.0))).put(axis, next)
                onChange(all.put(index, updated))
            }
        }
        EditorTextAction(stringResource(R.string.videos_form_remove_point), Icons.Outlined.RemoveCircleOutline, {
            onChange(JSONArray(points.toString()).apply { remove(index) })
        }, destructive = true)
    }
    EditorTextAction(stringResource(R.string.videos_form_add_point), Icons.Outlined.AddCircleOutline, {
        onChange(JSONArray(points.toString()).put(JSONArray(listOf(0.5, 0.5))))
    }, Modifier.testTag("$tag.add"))
}

// MARK: - Model helpers

/** Every selected timeline clip, in track order. */
val VideosModel.selectedClips: List<JSONObject>
    get() {
        val selection = sequence.optJSONArray("selection")
        val ids = (0 until (selection?.length() ?: 0)).map { selection!!.optLong(it) }.toSet()
        return tracks.flatMap { it.optJSONArray("items").objects() }.filter { it.optLong("clip") in ids }
    }

/** The sequence frame in pixels (1920 × 1080 until a project is open). */
val VideosModel.frameSize: Pair<Double, Double>
    get() {
        val settings = sequence.optJSONObject("settings")
        val w = settings?.optLong("width") ?: 0; val h = settings?.optLong("height") ?: 0
        return (if (w > 0) w else 1920).toDouble() to (if (h > 0) h else 1080).toDouble()
    }

/** The selected clip's source size in pixels (masks and the anchor point live there); null when unknown. */
val VideosModel.sourceSize: Pair<Double, Double>?
    get() {
        val size = selected?.optJSONArray("sourceSize") ?: return null
        val w = size.optDouble(0, 0.0); val h = size.optDouble(1, 0.0)
        return if (size.length() == 2 && w > 0 && h > 0) w to h else null
    }

/** Frames per second, rounded (timecode's frame field). */
val VideosModel.nominalFps: Long
    get() {
        val rate = sequence.optJSONObject("settings")?.optJSONObject("frame_rate")
        return max(1L, Math.round((rate?.optDouble("num", 30.0) ?: 30.0) / (rate?.optDouble("den", 1.0) ?: 1.0).coerceAtLeast(1.0)))
    }

/** Effect controls' effect (an index into the selected clip's effects): the one picked in its menu, else the one added
 *  last that the person applied (not a built-in one such as Motion). */
val VideosModel.effectFormIndex: Int
    get() {
        val clip = selected ?: return 0
        effectFormChoice?.let { (id, index) -> if (id == clip.optLong("clip")) return index }
        val applied = commands.objects().firstOrNull { it.optString("id") == "effects.apply" }?.optJSONArray("fields").objects()
            .firstOrNull { it.optString("name") == "effect" }?.optJSONArray("choices").let { c -> (0 until (c?.length() ?: 0)).map { c!!.optString(it) }.toSet() }
        return clip.optJSONArray("effects").objects().indexOfLast { it.optString("effect") in applied }.coerceAtLeast(0)
    }

/**
 * The open form [commandId] shows a mask (Mask controls on a clip with one) or an effect's points (Effect controls on an
 * effect with a crosshair parameter) on the preview. Worked out from the form's own state, so the panel lays out without
 * its scrim from the first frame (the preview target follows a frame later).
 */
fun VideosModel.formShowsPreview(commandId: String?): Boolean {
    // The Title panel: the title is typed and chosen on the preview above it.
    if (commandId == VideoTitleModel.PANEL_ID) return true
    // The Transition panel: Undo, the preview and the timeline's scrubbing stay in reach.
    if (commandId == VideoTimelineModel.PANEL_ID) return true
    val clip = selected ?: return false
    return when (commandId) {
        "masks.set" -> snapshot.optJSONObject("masks")?.optJSONArray("masks").objects().any { it.optLong("clip") == clip.optLong("clip") }
        "effects.setParam" -> {
            val id = clip.optJSONArray("effects").objects().getOrNull(effectFormIndex)?.optString("effect") ?: return false
            effectDefinition(id).optJSONArray("paramInfo").objects().any { VideoPreviewShapes.isPreviewPoint(it, id) }
        }
        else -> false
    }
}

fun VideosModel.effectDefinition(id: String): JSONObject = snapshot.optJSONArray("effects").objects().firstOrNull { it.optString("id") == id } ?: JSONObject()

/** The working space `sequence.settings` sets: Rec. 709, or Rec. 2100 PQ / HLG. */
val VideosModel.workingSpace: String
    get() {
        if (!isHDR) return "rec709"
        return if (sequence.optJSONObject("settings")?.optJSONObject("color")?.optString("working")?.lowercase()?.contains("hlg") == true) "rec2100-hlg" else "rec2100-pq"
    }

/** The editor's view state for the forms' sliders ([VideoSliderControl]): with it, a slider field that loses the keyboard
 *  to a layout change takes it back. Provided by the editor around the open form; null elsewhere. */
internal val VideoSliderMoves = androidx.compose.runtime.compositionLocalOf<VideoEditorViewState?> { null }
