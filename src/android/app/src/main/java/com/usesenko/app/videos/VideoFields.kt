package com.usesenko.app.videos

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoFootnote
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.direction.physicalPosition
import com.usesenko.app.ui.editor.EditorPrimaryAction
import com.usesenko.app.ui.editor.EditorTextAction
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import kotlin.math.roundToInt
import org.json.JSONArray
import org.json.JSONObject

// The Videos tool forms. From the editor: the curated forms (VideoCommandLabels) and the custom ones for trim and move,
// effect controls, masks and the mixer, in the one control language (VideoControls.kt). From All editing commands
// ([advanced]): the raw generic form for every command. iOS twin: src/ios/Videos/UI/VideoTools.swift.

@Composable
internal fun CommandForm(tool: JSONObject, model: VideosModel, advanced: Boolean = false, open: (String) -> Unit = {}, dismiss: () -> Unit) {
    val id = tool.optString("id")
    val labels = VideoCommandLabels.table[id]
    when {
        advanced -> RawForm(tool, model, dismiss)
        id == VideoTitleModel.PANEL_ID -> VideoTitlePanel(model, dismiss)
        id == VideoTimelineModel.PANEL_ID -> VideoTransitionPanel(model, dismiss)
        id == "effects.setParam" -> EffectForm(model, open, dismiss)
        id == "timeline.move" || id == "timeline.trim" -> ClipTimingForm(tool, model, dismiss)
        id == "masks.add" || id == "masks.set" -> MaskForm(model, id == "masks.add", open, dismiss)
        id == "mixer.setStrip" -> MixerForm(model, dismiss)
        labels != null -> CuratedForm(tool, labels, model, dismiss)
        else -> RawForm(tool, model, dismiss)
    }
}

/**
 * What a form opens with: the selection, the playhead, defaults. A new title is a new clip: never the selected one.
 * Audio gain with one clip selected targets that clip's sound ([VideoClipQuick.audioGainFormClips]), as Volume does.
 * [newText]: the engine's default title text in the app's language (tour item 12); null keeps the engine's.
 */
private fun initialParams(tool: JSONObject, model: VideosModel, newText: String? = null): JSONObject = JSONObject().apply {
    val creates = tool.optString("id") == "graphics.newText"
    val sound = if (tool.optString("id") == "clip.audioGain") VideoClipQuick.audioGainFormClips(model.sequence) else null
    tool.optJSONArray("fields").objects().forEach { field ->
        val name = field.getString("name")
        val selected = model.selected
        val initial = when {
            name == "clip" && selected != null && !creates -> selected.getLong("clip")
            name == "clips" && sound != null -> JSONArray(sound)
            name == "clips" && selected != null && !creates -> JSONArray().put(selected.getLong("clip"))
            name == "time" -> model.sequence.optLong("playhead")
            name == "frame" -> model.frame
            !field.isNull("default") && field.has("default") -> field.get("default")
            !field.optBoolean("optional") -> field.initial()
            else -> null
        }
        if (initial != null) put(name, initial)
    }
    if (tool.optString("id") == "file.newColorMatte" && !has("color")) put("color", VideoColor.DEFAULT_HEX)
    if (newText != null && tool.optString("id") == "graphics.newText" && optString("text") == VideoDefaultNames.ENGINE_NEW_TEXT) put("text", newText)
    if (tool.optString("id") == "sequence.settings") put("workingSpace", model.workingSpace)
    // The first effect the selected clip can take: the engine's first choice is a picture effect, which a sound clip would
    // not get.
    if (tool.optString("id") == "effects.apply") tool.optJSONArray("fields").objects().firstOrNull { it.optString("name") == "effect" }?.let { field ->
        VideoClipQuick.addableEffects(model.snapshot.optJSONArray("effects").objects(), field.choiceSet(), model.selected, model.sequence)
            .firstOrNull()?.let { put("effect", it.optString("id")) }
    }
}

/** A field's `choices`, empty when it lists none. */
private fun JSONObject?.choiceSet(): Set<String> = this?.optJSONArray("choices").let { choices -> (0 until (choices?.length() ?: 0)).map { choices!!.optString(it) }.toSet() }

/** The engine's default names, shown in the app's language. They are project content once the user renames them. */
object VideoDefaultNames {
    /** `graphics.newText`'s default text. */
    const val ENGINE_NEW_TEXT = "New Text" // l10n-ok: the engine's default, compared, never shown
    private val MASK = Regex("Mask \\((\\d+)\\)") // l10n-ok: the engine's default mask name, matched
    /** A mask the engine named `Mask (n)` reads as [localized] (n); any other name as it is. */
    inline fun mask(name: String, localized: (Int) -> String): String =
        maskNumber(name)?.let(localized) ?: name
    fun maskNumber(name: String): Int? = MASK.matchEntire(name)?.groupValues?.get(1)?.toIntOrNull()
}

/** JSON in a fixed key order, so two forms' values compare by content. */
internal fun canonicalJson(value: Any?): String = when (value) {
    is JSONObject -> value.keys().asSequence().sorted().joinToString(",", "{", "}") { "\"$it\":" + canonicalJson(value.opt(it)) }
    is JSONArray -> (0 until value.length()).joinToString(",", "[", "]") { canonicalJson(value.opt(it)) }
    is Number -> value.toDouble().toString()
    null, JSONObject.NULL -> "null"
    else -> JSONObject.quote(value.toString())
}

// MARK: - Curated form

/**
 * A curated command from its label table: sliders, swatches, toggles, menus, timecode and text in the table's order;
 * hidden fields keep what the form filled. Creating (a color clip, a title), adding an effect and one-tap tools apply
 * as they open; the rest edit what is there and apply only once something changed.
 */
@Composable private fun CuratedForm(tool: JSONObject, labels: VideoCommandLabel, model: VideosModel, dismiss: () -> Unit) {
    val id = tool.optString("id")
    val fields = tool.optJSONArray("fields").objects()
    val newText = stringResource(R.string.videos_new_text)
    var params by remember(tool) { mutableStateOf(initialParams(tool, model, newText)) }
    val initial = remember(tool) { canonicalJson(params) }
    var fonts by remember { mutableStateOf<List<JSONObject>>(emptyList()) }
    val visible = labels.params.filter { (name, label) -> label.control != VideoParamControl.HIDDEN && fields.any { it.optString("name") == name } }.keys.toList()
    val creates = id in listOf("file.newColorMatte", "graphics.newText")
    val targetsClip = model.selected != null && !creates && fields.any { it.optString("name") in listOf("clip", "clips") }
    val needsChange = !creates && visible.isNotEmpty() && labels.params.values.none { it.choicesFrom == "effects" }
    val changed = canonicalJson(params) != initial
    val valid = tool.optBoolean("enabled") && fields.all { it.accepts(params.opt(it.getString("name"))) }
    if (labels.params.values.any { it.choicesFrom == "fonts" }) LaunchedEffect(Unit) { fonts = model.titleFonts() }
    fun set(name: String, value: Any?) { params = JSONObject(params.toString()).apply { if (value == null) remove(name) else put(name, value) } }

    VideoFormScaffold(model, valid && (changed || !needsChange) && !model.busy, changed, { model.runEdit(id, params, onSuccess = dismiss) }) {
        VideoFormSection(header = if (targetsClip) stringResource(R.string.videos_form_applies_to, model.selected!!.mediaName()) else null) {
            visible.forEach { name -> CuratedRow(id, name, labels.params.getValue(name), fields.firstOrNull { it.optString("name") == name }, params, model, fonts, ::set) }
            if (visible.isEmpty()) Text(stringResource(R.string.videos_form_no_settings_needed), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 12.dp))
        }
        if (!tool.optBoolean("enabled")) tool.optString("reason").takeIf { it.isNotBlank() }?.let { SenkoFootnote(it) }
    }
}

@Composable private fun CuratedRow(command: String, name: String, label: VideoParamLabel, field: JSONObject?, params: JSONObject, model: VideosModel,
                                   fonts: List<JSONObject>, set: (String, Any?) -> Unit) {
    val tag = "videos.form.$command.$name"
    val title = stringResource(label.label)
    when (label.control) {
        VideoParamControl.SLIDER -> {
            val step = label.step?.toDouble()
            if (field?.optString("kind") == "array" || (params.opt(name) as? JSONArray)?.length()?.let { it > 0 } == true) {
                val array = params.optJSONArray(name)
                for (axis in 0..1) {
                    val axisTitle = if (name == "size" || name == "box") stringResource(if (axis == 0) R.string.videos_form_width else R.string.videos_form_height)
                        else "$title ${if (axis == 0) "X" else "Y"}"
                    VideoSliderControl(axisTitle, array?.optDouble(axis, 0.0) ?: 0.0, curatedRange(label, axis, model), step, label.unit, "$tag.${if (axis == 0) "x" else "y"}") { next ->
                        val updated = JSONArray((0..1).map { array?.optDouble(it, 0.0) ?: 0.0 }).put(axis, next)
                        set(name, updated)
                    }
                }
            } else {
                val current = (params.opt(name) as? Number)?.toDouble() ?: (field?.opt("default") as? Number)?.toDouble()
                    ?: 0.0.coerceIn((label.min ?: 0f).toDouble(), (label.max ?: 0f).toDouble().coerceAtLeast((label.min ?: 0f).toDouble()))
                VideoSliderControl(title, current, curatedRange(label, null, model), step, label.unit, tag) { next ->
                    set(name, if (field?.optString("kind") == "integer") Math.round(next) else next)
                }
            }
        }
        VideoParamControl.SWATCH -> VideoColorRow(title, VideoColor.color(params.optString(name).ifEmpty { VideoColor.DEFAULT_HEX }), model, tag) { set(name, VideoColor.hex(it)) }
        VideoParamControl.TOGGLE -> VideoToggleRow(title, (params.opt(name) as? Boolean) ?: (field?.opt("default") as? Boolean) ?: false, tag) { set(name, it) }
        VideoParamControl.MENU -> {
            val options = curatedOptions(label, field, params, model, fonts)
            VideoMenuRow(title, options, params.optString(name).ifEmpty { options.firstOrNull()?.first.orEmpty() }, tag,
                enabled = label.choicesFrom != "fonts.styles" || params.optString("font").isNotEmpty()) { value ->
                set(name, value.ifEmpty { null })
                // A family's styles change with it.
                if (name == "font") set("fontStyle", null)
            }
        }
        VideoParamControl.TIMECODE -> {
            val perFrame = model.ticksPerFrame.coerceAtLeast(1)
            VideoTimecodeField(title, params.optLong(name) / perFrame, 0L..Long.MAX_VALUE / perFrame, model.nominalFps, tag, playhead = model.frame) { set(name, it * perFrame) }
        }
        VideoParamControl.TEXT -> VideoTextRow(title, params.optString(name), tag) { set(name, it) }
        VideoParamControl.HIDDEN -> Unit
    }
}

/** The slider's range: the table's; a `frame` / `source` bound takes the sequence's (or the clip source's) width (x, w)
 *  or height (y, h). */
private fun curatedRange(label: VideoParamLabel, axis: Int?, model: VideosModel): ClosedFloatingPointRange<Double> {
    val low = (label.min ?: 0f).toDouble()
    val space = if (label.bound == "source") model.sourceSize ?: model.frameSize else model.frameSize
    val high = label.max?.toDouble() ?: if (label.bound != null) (if (axis == 1) space.second else space.first) else 100.0
    return low..maxOf(low + (label.step ?: 1f), high)
}

@Composable private fun curatedOptions(label: VideoParamLabel, field: JSONObject?, params: JSONObject, model: VideosModel, fonts: List<JSONObject>): List<Pair<String, String>> {
    val fixed = label.choices.map { (value, res) -> value to stringResource(res) }
    val default = stringResource(R.string.videos_form_default)
    return when (label.choicesFrom) {
        "effects" -> {
            fixed + VideoClipQuick.addableEffects(model.snapshot.optJSONArray("effects").objects(), field.choiceSet(), model.selected, model.sequence)
                .map { it.optString("id") to videoEffectText(it.optString("name"), VideoEffectRole.NAME) }
        }
        "fonts" -> listOf("" to default) + fonts.map { it.optString("family") to it.optString("family") }
        "fonts.styles" -> {
            val family = fonts.firstOrNull { it.optString("family") == params.optString("font") }
            val styles = family?.optJSONArray("styles")
            listOf("" to default) + (0 until (styles?.length() ?: 0)).map { index ->
                val style = styles!!.opt(index)
                val text = (style as? JSONObject)?.optString("name") ?: style.toString()
                text to text
            }
        }
        else -> fixed
    }
}

// MARK: - Raw form (All editing commands)

/** The generic form: one control per engine field, optional fields under More options. All editing commands only. */
@Composable private fun RawForm(tool: JSONObject, model: VideosModel, dismiss: () -> Unit) {
    var params by remember(tool) { mutableStateOf(initialParams(tool, model)) }
    val initial = remember(tool) { canonicalJson(params) }
    val fields = tool.optJSONArray("fields").objects()
    // The selected clip already fills clip fields, so they are not asked for again.
    val visible = fields.filter { !(model.selected != null && it.getString("name") in listOf("clip", "clips")) }
    @Composable fun control(field: JSONObject) {
        ValueControl(field, params.opt(field.getString("name"))) { value ->
            params = JSONObject(params.toString()).apply { if (value == null) remove(field.getString("name")) else put(field.getString("name"), value) }
        }
    }
    VideoFormScaffold(model, !model.busy && tool.optBoolean("enabled") && fields.all { it.accepts(params.opt(it.getString("name"))) },
        canonicalJson(params) != initial, { model.runEdit(tool.getString("id"), params, onSuccess = dismiss) }) {
        val selected = model.selected
        VideoFormSection(header = if (selected != null && fields.any { it.getString("name") in listOf("clip", "clips") }) stringResource(R.string.videos_form_applies_to, selected.mediaName()) else null) {
            visible.filter { !it.optBoolean("optional") }.forEach { control(it) }
            if (fields.isEmpty()) Text(stringResource(R.string.videos_form_no_settings_needed), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 12.dp))
        }
        val optional = visible.filter { it.optBoolean("optional") }
        if (optional.isNotEmpty()) VideoFormSection(header = stringResource(R.string.videos_form_more_options)) { optional.forEach { control(it) } }
        if (!tool.optBoolean("enabled")) tool.optString("reason").takeIf { it.isNotBlank() }?.let { SenkoFootnote(it) }
    }
}

internal fun JSONObject.initial(): Any = when {
    has("default") && !isNull("default") -> get("default")
    else -> when (optString("kind")) {
        "object" -> JSONObject().apply { this@initial.optJSONArray("children").objects().filter { !it.optBoolean("optional") }.forEach { put(it.getString("name"), it.initial()) } }
        "array" -> JSONArray()
        "path" -> JSONObject().put("closed", true).put("vertices", JSONArray())
        "bool" -> false
        "integer", "time" -> 0L
        "number" -> 0.0
        "color" -> VideoColor.DEFAULT_HEX
        "choice" -> optJSONArray("choices")?.optString(0).orEmpty()
        else -> ""
    }
}

private fun validInput(value: Any?): Boolean = when (value) {
    is JSONObject -> !value.has("__invalidVideoField") && value.keys().asSequence().all { validInput(value.opt(it)) }
    is JSONArray -> (0 until value.length()).all { validInput(value.opt(it)) }
    is Number -> value.toDouble().isFinite()
    else -> true
}

internal fun JSONObject.accepts(value: Any?): Boolean {
    if (value == null || value == JSONObject.NULL) return optBoolean("optional")
    if (!validInput(value)) return false
    return when (optString("kind")) {
        "path" -> validPath(value)
        "integer", "time" -> value is Long || value is Int
        "number" -> value is Number
        "color" -> value is String && Regex("^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$").matches(value)
        "object" -> value is JSONObject && optJSONArray("children").objects().all { it.accepts(value.opt(it.getString("name"))) }
        "array" -> value is JSONArray && (0 until value.length()).all { optJSONArray("children")?.optJSONObject(0)?.accepts(value.opt(it)) != false }
        else -> true
    }
}

/** The raw control for one engine field (All editing commands only): nested objects and lists, typed numbers and the
 *  value type menu stay here, behind Advanced. */
@Composable
internal fun ValueControl(field: JSONObject, value: Any?, change: (Any?) -> Unit) {
    val name = videoFieldLabel(field.getString("name"))
    val optional = field.optBoolean("optional")
    val tag = "videos.form.raw.${field.getString("name")}"
    if (optional && field.optString("kind") == "bool") { VideoSwitchRow(name, value as? Boolean ?: false) { change(if (it) true else null) }; return }
    if (optional) VideoSwitchRow(stringResource(R.string.videos_raw_set, name), value != null) { change(if (it) field.initial() else null) }
    if (value == null && optional) return
    when (field.optString("kind")) {
        "path" -> PathControl(value, change)
        "object" -> {
            Text(name, style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(top = 8.dp))
            Column(Modifier.padding(start = 12.dp)) {
                field.optJSONArray("children").objects().forEach { child ->
                    ValueControl(child, (value as? JSONObject)?.opt(child.getString("name"))) { v ->
                        change(JSONObject(value?.toString() ?: "{}").apply { if (v == null) remove(child.getString("name")) else put(child.getString("name"), v) })
                    }
                }
            }
        }
        "array" -> {
            Text(name, style = MaterialTheme.typography.labelLarge, modifier = Modifier.padding(top = 8.dp))
            val array = value as? JSONArray ?: JSONArray()
            val child = field.optJSONArray("children")?.optJSONObject(0)
            for (index in 0 until array.length()) {
                if (child != null) ValueControl(child, array.opt(index)) { v -> change(JSONArray(array.toString()).put(index, v ?: JSONObject.NULL)) }
                EditorTextAction(stringResource(R.string.videos_raw_remove_entry), Icons.Outlined.RemoveCircleOutline, { change(JSONArray(array.toString()).apply { remove(index) }) }, destructive = true)
            }
            EditorTextAction(stringResource(R.string.videos_raw_add_entry), Icons.Outlined.AddCircleOutline, { change(JSONArray(array.toString()).put(child?.initial() ?: "")) })
        }
        "bool" -> VideoSwitchRow(name, value as? Boolean ?: false) { change(it) }
        "choice" -> {
            val choices = field.optJSONArray("choices") ?: JSONArray()
            VideoMenuRow(name, (0 until choices.length()).map { choices.getString(it) to choices.getString(it) }, value?.toString() ?: "", tag) { change(it) }
        }
        "value" -> {
            // A union: its type from a menu (no default FilterChip row).
            var type by remember { mutableStateOf(when (value) { is Boolean -> "toggle"; is Long, is Int -> "id"; is Number -> "number"; else -> "text" }) }
            VideoMenuRow(stringResource(R.string.videos_raw_type, name), listOf("text" to stringResource(R.string.videos_raw_type_text), "id" to stringResource(R.string.videos_raw_type_id),
                "number" to stringResource(R.string.videos_raw_type_number), "toggle" to stringResource(R.string.videos_raw_type_toggle)), type, "$tag.type") { picked ->
                type = picked; change(when (picked) { "id" -> 0L; "number" -> 0.0; "toggle" -> false; else -> "" })
            }
            if (type == "toggle") VideoSwitchRow(name, value as? Boolean ?: false) { change(it) }
            else key(type) { NumberOrText(name, value?.toString().orEmpty(), parser = { when (type) { "id" -> it.toLongOrNull(); "number" -> it.toDoubleOrNull()?.takeIf(Double::isFinite); else -> it } }, change = change) }
        }
        "integer" -> NumberOrText(name, value?.toString() ?: "0", stringResource(R.string.videos_raw_whole_number), { it.toLongOrNull() }, change)
        "number" -> NumberOrText(if (field.getString("name") == "seconds") stringResource(R.string.videos_raw_duration_seconds) else name, value?.toString() ?: "0", parser = { it.toDoubleOrNull()?.takeIf(Double::isFinite) }, change = change)
        "time" -> NumberOrText(stringResource(R.string.videos_raw_seconds, name), if (value is Number) (value.toDouble() / 254_016_000_000).toString() else (value as? JSONObject)?.optString("__invalidVideoField") ?: "0", parser = {
            it.toDoubleOrNull()?.times(254_016_000_000)?.takeIf { ticks -> ticks.isFinite() && ticks >= Long.MIN_VALUE.toDouble() && ticks < Long.MAX_VALUE.toDouble() }?.let { ticks -> kotlin.math.round(ticks).toLong() }
        }, change = change)
        "color" -> NumberOrText(name, value?.toString().orEmpty(), stringResource(R.string.videos_raw_hex), { it.takeIf { hex -> Regex("^#[0-9a-fA-F]{6}([0-9a-fA-F]{2})?$").matches(hex) } }, change)
        else -> NumberOrText(name, value?.toString().orEmpty(), parser = { it }, change = change)
    }
}

@Composable private fun NumberOrText(name: String, initial: String, error: String? = null, parser: (String) -> Any?, change: (Any?) -> Unit) {
    var text by remember(name) { mutableStateOf(initial) }
    var invalid by remember { mutableStateOf(false) }
    LaunchedEffect(initial) {
        val parsed = parser(initial)
        if (parsed != null && parsed.toString() != parser(text)?.toString()) { text = initial; invalid = false }
    }
    SenkoField(name, text, { text = it; val parsed = parser(it.trim()); invalid = parsed == null; change(parsed ?: JSONObject().put("__invalidVideoField", it)) },
        isError = invalid, supportingText = if (invalid) error ?: stringResource(R.string.videos_raw_finite) else null, modifier = Modifier.fillMaxWidth())
}

private fun validPath(value: Any?): Boolean {
    val vertices = (value as? JSONObject)?.optJSONArray("vertices") ?: return false
    return vertices.length() >= 3 && vertices.objects().size == vertices.length() && vertices.objects().all { vertex ->
        listOf("p", "in", "out").all { key ->
            val point = vertex.optJSONArray(key)
            point?.length() == 2 && (0..1).all { point.opt(it) is Number && point.getDouble(it).isFinite() }
        }
    }
}

/** Clip-pixel vertices and relative Bézier handles (All editing commands). Keeps the engine's full path geometry. */
@Composable private fun PathControl(value: Any?, change: (Any?) -> Unit) {
    val path = value as? JSONObject ?: JSONObject().put("closed", true).put("vertices", JSONArray())
    val vertices = path.optJSONArray("vertices") ?: JSONArray()
    VideoSwitchRow(stringResource(R.string.videos_raw_closed_path), path.optBoolean("closed", true)) { change(JSONObject(path.toString()).put("closed", it)) }
    SenkoFootnote(stringResource(R.string.videos_raw_path_footer))
    for (index in 0 until vertices.length()) {
        var expanded by remember(index) { mutableStateOf(false) }
        EditorTextAction(stringResource(R.string.videos_raw_vertex, index + 1), if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, { expanded = !expanded })
        if (expanded) {
            val vertex = vertices.optJSONObject(index) ?: JSONObject()
            var handles by remember(index) { mutableStateOf(false) }
            listOf("p", "in", "out").filter { it == "p" || handles }.forEach { key ->
                for (axis in 0..1) {
                    val current = vertex.optJSONArray(key)?.opt(axis) ?: 0.0
                    NumberOrText(stringResource(when (key) { "p" -> R.string.videos_raw_position_axis; "in" -> R.string.videos_raw_incoming_axis; else -> R.string.videos_raw_outgoing_axis }, if (axis == 0) "X" else "Y"), current.toString(), parser = { it.toDoubleOrNull()?.takeIf(Double::isFinite) }) { coordinate ->
                        val point = vertex.optJSONArray(key)?.let { JSONArray(it.toString()) } ?: JSONArray().put(0.0).put(0.0)
                        val next = JSONObject(vertex.toString()).put(key, point.put(axis, coordinate))
                        change(JSONObject(path.toString()).put("vertices", JSONArray(vertices.toString()).put(index, next)))
                    }
                }
            }
            EditorTextAction(stringResource(if (handles) R.string.videos_raw_hide_handles else R.string.videos_raw_handles), Icons.Outlined.Timeline, { handles = !handles })
            EditorTextAction(stringResource(R.string.videos_raw_remove_vertex), Icons.Outlined.RemoveCircleOutline, { change(JSONObject(path.toString()).put("vertices", JSONArray(vertices.toString()).apply { remove(index) })) }, destructive = true)
        }
    }
    EditorTextAction(stringResource(R.string.videos_raw_add_vertex), Icons.Outlined.Polyline, {
        val zero = JSONArray().put(0.0).put(0.0)
        change(JSONObject(path.toString()).put("vertices", JSONArray(vertices.toString()).put(JSONObject().put("p", zero).put("in", zero).put("out", zero))))
    })
    if (!validPath(path)) VideoValidationNote(stringResource(R.string.videos_raw_path_invalid))
}

// MARK: - Trim and move

/**
 * Trim: the edge and mode menus and one "Trim by" timecode row with frame steppers. Move: one timecode row per selected
 * clip editing its start (clip and track kept), then Insert and Move linked clips.
 */
@Composable private fun ClipTimingForm(tool: JSONObject, model: VideosModel, dismiss: () -> Unit) {
    val id = tool.optString("id")
    val moving = id == "timeline.move"
    val labels = VideoCommandLabels.table[id]
    val clips = model.selectedClips
    fun trackOf(clip: JSONObject) = model.tracks.firstOrNull { track -> track.optJSONArray("items").objects().any { it.optLong("clip") == clip.optLong("clip") } }
    var starts by remember { mutableStateOf(clips.associate { it.optLong("clip") to it.optLong("startFrame") }) }
    var delta by remember { mutableLongStateOf(0L) }
    var edge by remember { mutableStateOf("out") }
    var mode by remember { mutableStateOf("regular") }
    var insert by remember { mutableStateOf(false) }
    var linked by remember { mutableStateOf(true) }
    val locked = clips.any { trackOf(it)?.optBoolean("locked") == true }
    val limit = Long.MAX_VALUE / model.ticksPerFrame.coerceAtLeast(1)
    val valid = clips.isNotEmpty() && !locked && tool.optBoolean("enabled") && !model.busy &&
        if (moving) VideoClipQuick.moved(clips, starts).isNotEmpty() else delta != 0L
    val current = listOf(starts, delta, edge, mode, insert, linked)
    val loaded = remember { current }
    fun label(param: String) = labels?.params?.get(param)?.label
    @Composable fun options(param: String) = labels?.params?.get(param)?.choices.orEmpty().map { (value, res) -> value to stringResource(res) }
    VideoFormScaffold(model, valid, current != loaded, {
        if (moving) {
            val moves = JSONArray()
            VideoClipQuick.moved(clips, starts).forEach { clip ->
                val frame = starts[clip.optLong("clip")] ?: clip.optLong("startFrame")
                if (frame <= limit) moves.put(JSONObject().put("clip", clip.getLong("clip")).put("track", trackOf(clip)?.optLong("id") ?: 0).put("time", frame * model.ticksPerFrame))
            }
            model.runEdit(id, JSONObject().put("moves", moves).put("insert", insert).put("copy", false).put("linked", linked), onSuccess = dismiss)
        } else clips.firstOrNull()?.let { clip ->
            model.runEdit(id, JSONObject().put("clip", clip.getLong("clip")).put("edge", edge).put("mode", mode).put("delta", delta * model.ticksPerFrame), onSuccess = dismiss)
        }
    }) {
        when {
            clips.isEmpty() -> SenkoFootnote(stringResource(R.string.videos_form_select_clip))
            locked -> SenkoFootnote(stringResource(R.string.videos_form_unlock_track))
            moving -> {
                VideoFormSection(header = if (clips.size == 1) clips.first().mediaName() else null) {
                    clips.forEach { clip ->
                        val key = clip.optLong("clip")
                        val start = stringResource(label("moves") ?: R.string.videos_label_start)
                        VideoTimecodeField(if (clips.size == 1) start else (listOf(clip.mediaName()) + listOfNotNull(VideoClipQuick.trackCode(clip, model.sequence)) + start).joinToString(" · "), starts[key] ?: clip.optLong("startFrame"), 0L..limit, model.nominalFps,
                            if (clips.size == 1) "videos.form.timeline.move.moves" else "videos.form.timeline.move.moves.$key", playhead = model.frame) { starts = starts + (key to it) }
                    }
                }
                VideoFormSection(footer = stringResource(if (insert) R.string.videos_form_insert_footer else R.string.videos_form_overwrite_footer)) {
                    VideoToggleRow(stringResource(label("insert") ?: R.string.videos_label_insert_and_shift_clips), insert, "videos.form.timeline.move.insert") { insert = it }
                    VideoToggleRow(stringResource(label("linked") ?: R.string.videos_label_move_linked_clips), linked, "videos.form.timeline.move.linked") { linked = it }
                }
            }
            else -> {
                VideoFormSection(header = clips.first().mediaName(), footer = stringResource(if (mode == "ripple") R.string.videos_form_ripple_footer else R.string.videos_form_regular_footer)) {
                    VideoMenuRow(stringResource(label("edge") ?: R.string.videos_label_edge), options("edge"), edge, "videos.form.timeline.trim.edge") { edge = it }
                    VideoMenuRow(stringResource(label("mode") ?: R.string.videos_label_mode), options("mode"), mode, "videos.form.timeline.trim.mode") { mode = it }
                }
                VideoFormSection(footer = stringResource(R.string.videos_form_trim_footer)) {
                    VideoTimecodeField(stringResource(label("delta") ?: R.string.videos_label_trim_by), delta, -limit..limit, model.nominalFps, "videos.form.timeline.trim.delta", signed = true) { delta = it }
                }
            }
        }
    }
}

// MARK: - Effect controls

/**
 * The selected clip's effects: one menu picks the effect, then every parameter from the engine's paramInfo (sliders over
 * its soft range with its unit, angles −180…180°, toggles, menus, swatches). Point parameters are crosshairs on the
 * paused preview (a drag writes one at once); their X/Y sliders, bounded by the source, wait in "Exact values" (Motion's
 * Position and offsets keep theirs in the list). Apply writes the changed parameters, as keyframes at the playhead when
 * asked.
 */
@Composable private fun EffectForm(model: VideosModel, open: (String) -> Unit, dismiss: () -> Unit) {
    val clip = model.selected
    val instances = clip?.optJSONArray("effects").objects()
    // The effect added last (not a built-in one such as Motion), or the one picked in the menu (kept on the model, so the
    // editor knows from the first frame whether this form shows points on the preview). A new selection starts over.
    val index = model.effectFormIndex
    DisposableEffect(Unit) { onDispose { model.effectFormChoice = null } }
    val instance = instances.getOrNull(index)
    val infos = model.effectDefinition(instance?.optString("effect").orEmpty()).optJSONArray("paramInfo").objects()
    val effectId = instance?.optString("effect").orEmpty()
    fun loaded(): Map<String, Any?> = infos.associate { info ->
        val param = info.optString("id")
        val stored = instance?.optJSONObject("params")?.optJSONObject(param)?.opt("value")
        param to (if (stored == null || stored == JSONObject.NULL) info.opt("default") else stored)
    }
    var values by remember(index, clip?.optLong("clip")) { mutableStateOf(loaded()) }
    // The values as the snapshot held them when loaded: an edit from elsewhere (a crosshair drag, Undo) replaces them.
    var base by remember(index, clip?.optLong("clip")) { mutableStateOf(values) }
    var changed by remember(index, clip?.optLong("clip")) { mutableStateOf(setOf<String>()) }
    var keyframe by remember(index) { mutableStateOf(false) }
    // The points with a crosshair (their sliders wait in Exact values).
    val pointInfos = infos.filter { VideoPreviewShapes.isPreviewPoint(it, effectId) }
    val pointIds = pointInfos.map { it.optString("id") }.toSet()
    val tool = model.previewTool
    // The project changed under the form: each parameter it changed takes the new value (an unsaved edit of it is
    // replaced); the others keep their edits.
    LaunchedEffect(model.snapshot.opt("revision")?.toString()) {
        val now = loaded()
        val moved = now.keys.filter { (now[it] ?: JSONObject.NULL).toString() != (base[it] ?: JSONObject.NULL).toString() }
        if (moved.isEmpty()) return@LaunchedEffect
        base = base + moved.associateWith { now[it] }; values = values + moved.associateWith { now[it] }; changed = changed - moved.toSet()
    }
    // The effect's point parameters as crosshairs on the preview, with the unsaved slider edits. They are this form's
    // (its generation, from when it appeared): the editor puts them away when the form closes (VideoFormOwner), never when
    // it moves between the bottom panel and the inspector; a reload landing after the form closed shows nothing.
    val generation = remember { model.formGeneration }
    LaunchedEffect(clip?.optLong("clip"), index, instances.size, values, changed) {
        if (tool.formGeneration != generation) return@LaunchedEffect
        if (clip == null || instance == null) { tool.endShape(owner = generation); return@LaunchedEffect }
        tool.showPoints(clip.optLong("clip"), index, owner = generation)
        tool.pointValues = values.filterKeys { it in changed && it in pointIds }
    }
    VideoFormScaffold(model, changed.isNotEmpty() && !model.busy && clip != null, changed.isNotEmpty() || keyframe, {
        // The changed parameters as one step "Edit <effect>" (VideosModel.applyEffectParams).
        model.applyEffectParams(values.filterKeys { it in changed }, index, keyframe, onSuccess = dismiss)
    }) {
        if (clip == null || instances.isEmpty()) {
            // An empty state that offers the next step (icon and label) instead of a dead end.
            SenkoSectionEmpty(stringResource(R.string.videos_form_no_effects), message = stringResource(R.string.videos_form_no_effects_detail), icon = Icons.Outlined.Filter,
                action = { Box(Modifier.widthIn(max = VIDEO_EMPTY_ACTION_MAX)) { EditorPrimaryAction(stringResource(R.string.videos_label_add_effect), Icons.Outlined.Filter, { open("effects.apply") }) } })
            return@VideoFormScaffold
        }
        VideoFormSection(header = clip.mediaName()) {
            VideoMenuRow(stringResource(R.string.videos_label_effect), instances.mapIndexed { i, effect ->
                val name = model.effectDefinition(effect.optString("effect")).optString("name").ifEmpty { effect.optString("effect") }
                i.toString() to videoEffectText(name, VideoEffectRole.NAME)
            }, index.toString(), "videos.form.effects.setParam.effect") { model.effectFormChoice = clip.optLong("clip") to (it.toIntOrNull() ?: 0) }
        }
        @Composable fun row(info: JSONObject) {
            val param = info.optString("id")
            key(index, param) {
                VideoEffectParamRow(info, values[param], model.frameSize, model.sourceSize, model, "videos.form.effects.setParam.$param", effect = effectId) { next ->
                    values = values + (param to next); changed = changed + param
                }
            }
        }
        VideoFormSection {
            infos.filter { it.optString("id") !in pointIds }.forEach { row(it) }
            if (infos.isEmpty()) Text(stringResource(R.string.videos_form_no_effect_settings), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 12.dp))
        }
        if (pointInfos.isNotEmpty()) VideoExactValues(model) { pointInfos.forEach { row(it) } }
        if (infos.any { it.optBoolean("animatable") }) VideoFormSection(footer = stringResource(R.string.videos_form_keyframe_footer)) {
            VideoToggleRow(stringResource(R.string.videos_form_keyframe), keyframe, "videos.form.effects.setParam.keyframe") { keyframe = it }
        }
    }
}

// MARK: - Masks

/**
 * Create mask: shape, then (in "Exact values") centre and size sliders in the clip's source pixels (the frame's until the
 * source size is known; a Bézier starts as that box). Creating opens Mask controls on the new mask. Mask controls: name,
 * inverted, mode, tracking, feather, opacity and expansion, with the mask drawn on the paused preview (drag a vertex, a
 * tangent or the inside).
 */
@Composable private fun MaskForm(model: VideosModel, creating: Boolean, open: (String) -> Unit, dismiss: () -> Unit) {
    val command = if (creating) "masks.add" else "masks.set"
    val labels = VideoCommandLabels.table[command]
    val clip = model.selected
    val masks = model.snapshot.optJSONObject("masks")?.optJSONArray("masks").objects().filter { it.optLong("clip") == clip?.optLong("clip") }
    fun maskKey(mask: JSONObject) = "${mask.optInt("effect")}-${mask.optInt("mask")}"
    // The engine's selected mask (the one just created), else the first.
    var selection by remember { mutableStateOf((masks.firstOrNull { it.optBoolean("selected") } ?: masks.firstOrNull())?.let(::maskKey).orEmpty()) }
    val mask = masks.firstOrNull { maskKey(it) == selection }
    val tool = model.previewTool
    // Mask controls draws its mask on the preview while it is open.
    val shown = if (creating || clip == null || mask == null) null else Triple(clip.optLong("clip"), mask.optInt("effect"), mask.optInt("mask"))
    // Its generation, from when it appeared: the editor puts the mask away when the form closes (VideoFormOwner).
    val generation = remember { model.formGeneration }
    LaunchedEffect(shown) {
        if (tool.formGeneration != generation) return@LaunchedEffect
        if (shown != null) tool.showMask(shown.first, shown.second, shown.third, owner = generation) else if (!creating) tool.endShape(owner = generation)
    }
    val bounds = model.sourceSize ?: model.frameSize
    var shape by remember { mutableStateOf("ellipse") }
    var centerX by remember { mutableDoubleStateOf(Math.round(bounds.first / 2).toDouble()) }
    var centerY by remember { mutableDoubleStateOf(Math.round(bounds.second / 2).toDouble()) }
    var width by remember { mutableDoubleStateOf(Math.round(bounds.first / 2).toDouble()) }
    var height by remember { mutableDoubleStateOf(Math.round(bounds.second / 2).toDouble()) }
    fun trackMethodOf(mask: JSONObject?): String {
        val method = mask?.optString("trackMethod").orEmpty().lowercase().filter(Char::isLetter)
        return listOf("position", "positionRotation", "positionScaleRotation").firstOrNull { it.lowercase() == method } ?: "position"
    }
    val resources = androidx.compose.ui.platform.LocalResources.current
    fun maskName(raw: String) = VideoDefaultNames.mask(raw) { n -> resources.getString(R.string.videos_mask_number, n) }
    val shownName = maskName(mask?.optString("name").orEmpty())
    var name by remember(selection) { mutableStateOf(shownName) }
    var inverted by remember(selection) { mutableStateOf(mask?.optBoolean("inverted") ?: false) }
    var mode by remember(selection) { mutableStateOf(mask?.optString("mode")?.lowercase()?.ifEmpty { null } ?: "add") }
    var trackMethod by remember(selection) { mutableStateOf(trackMethodOf(mask)) }
    var trackTouched by remember(selection) { mutableStateOf(false) }
    var feather by remember(selection) { mutableDoubleStateOf(mask?.optDouble("feather", 10.0) ?: 10.0) }
    var opacity by remember(selection) { mutableDoubleStateOf(mask?.optDouble("opacity", 100.0) ?: 100.0) }
    var expansion by remember(selection) { mutableDoubleStateOf(mask?.optDouble("expansion", 0.0) ?: 0.0) }
    val current = if (creating) listOf(shape, centerX, centerY, width, height) else listOf(name, inverted, mode, trackMethod, feather, opacity, expansion)
    val loaded = remember(selection) { current }
    val valid = clip != null && !model.busy && if (creating) width > 0 && height > 0 else mask != null && current != loaded
    fun label(param: String) = labels?.params?.get(param)
    @Composable fun options(param: String) = label(param)?.choices.orEmpty().map { (value, res) -> value to stringResource(res) }
    @Composable fun slider(param: String, value: Double, set: (Double) -> Unit) {
        val l = label(param)
        VideoSliderControl(stringResource(l?.label ?: R.string.videos_label_feather), value, (l?.min ?: 0f).toDouble()..(l?.max ?: 100f).toDouble(), l?.step?.toDouble(), l?.unit,
            "videos.form.masks.set.$param", onChange = set)
    }
    VideoFormScaffold(model, valid, current != loaded, {
        val selected = clip ?: return@VideoFormScaffold
        if (creating) {
            // No effect named: the engine masks the clip's Opacity.
            val params = JSONObject().put("clip", selected.getLong("clip")).put("shape", shape)
                .put("center", JSONArray(listOf(centerX, centerY))).put("size", JSONArray(listOf(width, height)))
            // The engine draws a Bézier only from points: it starts as the box.
            if (shape == "bezier") {
                val x0 = centerX - width / 2; val y0 = centerY - height / 2; val x1 = centerX + width / 2; val y1 = centerY + height / 2
                val vertices = JSONArray(listOf(x0 to y0, x1 to y0, x1 to y1, x0 to y1).map { (x, y) ->
                    JSONObject().put("p", JSONArray(listOf(x, y))).put("in", JSONArray(listOf(0.0, 0.0))).put("out", JSONArray(listOf(0.0, 0.0)))
                })
                params.put("path", JSONObject().put("closed", true).put("vertices", vertices))
            }
            // Then Mask controls on the new mask (the engine selects it), drawn on the preview to shape it there.
            model.runEdit("masks.add", params, onSuccess = { open("masks.set") })
        } else if (mask != null) {
            val params = JSONObject().put("clip", selected.getLong("clip")).put("effect", mask.getInt("effect")).put("mask", mask.getInt("mask"))
                .put("inverted", inverted).put("mode", mode).put("feather", feather).put("opacity", opacity).put("expansion", expansion).put("time", model.sequence.optLong("playhead"))
            if (trackTouched) params.put("trackMethod", trackMethod)
            // The name is written only when it was edited: a localized "Mask (1)" stays the engine's name.
            if (name != shownName) params.put("name", name)
            model.runEdit("masks.set", params, onSuccess = dismiss)
        }
    }) {
        when {
            clip == null -> SenkoFootnote(stringResource(R.string.videos_form_select_clip))
            creating -> {
                VideoFormSection(header = clip.mediaName(), footer = stringResource(R.string.videos_form_mask_preview_footer)) {
                    VideoMenuRow(stringResource(label("shape")?.label ?: R.string.videos_label_shape), options("shape"), shape, "videos.form.masks.add.shape") { shape = it }
                }
                VideoExactValues(model) {
                    val center = stringResource(label("center")?.label ?: R.string.videos_label_center)
                    VideoSliderControl("$center X", centerX, 0.0..maxOf(1.0, bounds.first), 1.0, "px", "videos.form.masks.add.center.x") { centerX = it }
                    VideoSliderControl("$center Y", centerY, 0.0..maxOf(1.0, bounds.second), 1.0, "px", "videos.form.masks.add.center.y") { centerY = it }
                    VideoSliderControl(stringResource(R.string.videos_form_width), width, 0.0..maxOf(1.0, bounds.first), 1.0, "px", "videos.form.masks.add.size.x") { width = it }
                    VideoSliderControl(stringResource(R.string.videos_form_height), height, 0.0..maxOf(1.0, bounds.second), 1.0, "px", "videos.form.masks.add.size.y") { height = it }
                }
            }
            masks.isEmpty() -> SenkoSectionEmpty(stringResource(R.string.videos_form_no_masks), message = stringResource(R.string.videos_form_no_masks_detail),
                icon = Icons.Outlined.PanoramaFishEye, action = { Box(Modifier.widthIn(max = VIDEO_EMPTY_ACTION_MAX)) { EditorPrimaryAction(stringResource(R.string.videos_label_create_mask), Icons.Outlined.Add, { open("masks.add") }) } })
            else -> {
                VideoFormSection(header = clip.mediaName()) {
                    if (masks.size > 1) VideoMenuRow(stringResource(R.string.videos_label_mask), masks.map { maskKey(it) to maskName(it.optString("name")) }, selection, "videos.form.masks.set.mask") { selection = it }
                    VideoTextRow(stringResource(label("name")?.label ?: R.string.videos_label_name), name, "videos.form.masks.set.name") { name = it }
                    VideoToggleRow(stringResource(label("inverted")?.label ?: R.string.videos_label_inverted), inverted, "videos.form.masks.set.inverted") { inverted = it }
                    VideoMenuRow(stringResource(label("mode")?.label ?: R.string.videos_label_mode), options("mode"), mode, "videos.form.masks.set.mode") { mode = it }
                    VideoMenuRow(stringResource(label("trackMethod")?.label ?: R.string.videos_label_tracking), options("trackMethod"), trackMethod, "videos.form.masks.set.trackMethod") {
                        trackMethod = it; trackTouched = true
                    }
                }
                VideoFormSection {
                    slider("feather", feather) { feather = it }
                    slider("opacity", opacity) { opacity = it }
                    slider("expansion", expansion) { expansion = it }
                }
                VideoFormSection {
                    EditorTextAction(stringResource(R.string.videos_form_delete_mask), Icons.Outlined.Delete, {
                        model.runEdit("masks.remove", JSONObject().put("clip", clip.getLong("clip")).put("effect", mask!!.getInt("effect")).put("mask", mask.getInt("mask")), onSuccess = dismiss)
                    }, Modifier.testTag("videos.form.masks.set.delete"), enabled = !model.busy && mask != null, destructive = true)
                }
            }
        }
    }
}

// MARK: - Mixer

/** One strip: the track menu (every strip, by name), volume and pan sliders, mute and solo, automation, and the output
 *  (Mix or a submix other than this one; the Mix strip has none). Apply waits for a change. */
@Composable private fun MixerForm(model: VideosModel, dismiss: () -> Unit) {
    val labels = VideoCommandLabels.table.getValue("mixer.setStrip")
    val strips = model.snapshot.optJSONObject("mixer")?.optJSONArray("strips").objects()
    var strip by remember { mutableStateOf(strips.firstOrNull()?.optString("ref").orEmpty()) }
    val selected = strips.firstOrNull { it.optString("ref") == strip }
    var volume by remember(strip) { mutableDoubleStateOf(selected?.optDouble("volumeDb", 0.0) ?: 0.0) }
    var pan by remember(strip) { mutableDoubleStateOf(selected?.optDouble("pan", 0.0) ?: 0.0) }
    var muted by remember(strip) { mutableStateOf(selected?.optBoolean("muted") ?: false) }
    var solo by remember(strip) { mutableStateOf(selected?.optBoolean("solo") ?: false) }
    var output by remember(strip) { mutableStateOf(selected?.optString("output")?.ifEmpty { null } ?: "Mix") } // l10n-ok: engine values
    var mode by remember(strip) { mutableStateOf(selected?.optString("mode")?.ifEmpty { null } ?: "Read") } // l10n-ok: engine values
    val current = listOf(volume, pan, muted, solo, output, mode)
    val loaded = remember(strip) { current }
    val isMix = selected?.optString("kind") == "mix"
    fun label(param: String) = labels.params.getValue(param)
    @Composable fun title(param: String) = stringResource(label(param).label)
    val center = stringResource(R.string.videos_form_center)
    val resources = androidx.compose.ui.platform.LocalResources.current
    VideoFormScaffold(model, !model.busy && selected != null && current != loaded, current != loaded, {
        val params = JSONObject().put("strip", strip).put("volumeDb", volume).put("mode", mode)
        if (!isMix) params.put("pan", pan).put("muted", muted).put("solo", solo).put("output", output)
        model.runEdit("mixer.setStrip", params, onSuccess = dismiss)
    }) {
        VideoFormSection {
            VideoMenuRow(title("strip"), VideoMixerChoices.strips(strips), strip, "videos.form.mixer.setStrip.strip") { strip = it }
            val v = label("volumeDb")
            VideoSliderControl(title("volumeDb"), volume, (v.min ?: -96f).toDouble()..(v.max ?: 15f).toDouble(), v.step?.toDouble(), v.unit, "videos.form.mixer.setStrip.volumeDb") { volume = it }
            if (!isMix) {
                VideoSliderControl(title("pan"), pan, -100.0..100.0, 1.0, null, "videos.form.mixer.setStrip.pan", origin = 0.0,
                    format = { VideoValueFormat.pan(it, center, { n -> resources.getString(R.string.videos_form_pan_left, n) }, { n -> resources.getString(R.string.videos_form_pan_right, n) }) }) { pan = it }
                VideoToggleRow(title("muted"), muted, "videos.form.mixer.setStrip.muted") { muted = it }
                VideoToggleRow(title("solo"), solo, "videos.form.mixer.setStrip.solo") { solo = it }
            }
        }
        VideoFormSection(footer = stringResource(R.string.videos_form_mixer_footer)) {
            VideoMenuRow(title("mode"), label("mode").choices.map { (value, res) -> value to stringResource(res) }, mode, "videos.form.mixer.setStrip.mode") { mode = it }
            if (!isMix) VideoMenuRow(title("output"), VideoMixerChoices.outputs(strips, strip, stringResource(R.string.videos_label_mix)), output, "videos.form.mixer.setStrip.output") { output = it }
        }
    }
}

// MARK: - Scaffold and shared rows

/**
 * What the open form tells its panel's header, which is the shell's: whether Apply can run, what it runs, and whether the
 * form holds a change that isn't in the project. A panel that writes as it is used (Title, Transition) never says so.
 */
@Stable
internal class VideoFormHeader {
    var canApply by mutableStateOf(false)
    var changed by mutableStateOf(false)
    /** Called only by the header's button, so a new one redraws nothing. */
    var apply: () -> Unit = {}

    fun reset() { canApply = false; changed = false; apply = {} }
}

/** An open form's content, scrolling under the panel's header, which it tells about Apply ([VideoFormHeader]). */
@Composable
internal fun VideoFormScaffold(model: VideosModel, canApply: Boolean = false, changed: Boolean = false, onApply: () -> Unit = {}, content: @Composable ColumnScope.() -> Unit) {
    // A value still being typed commits (its field leaves focus) before Apply reads the form.
    val focus = androidx.compose.ui.platform.LocalFocusManager.current
    val apply by rememberUpdatedState(onApply)
    SideEffect {
        model.formHeader.canApply = canApply
        model.formHeader.changed = changed
        model.formHeader.apply = { focus.clearFocus(); apply() }
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12), content = content)
}

/** A group of rows on the panel's own surface, with an optional label above and a note below. Label, rows and note share
 *  the panel's one edge: a card here would be the panel's own colour and only push its rows in. */
@Composable
internal fun VideoFormSection(header: String? = null, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
        if (header != null) Text(header, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.fillMaxWidth(), content = content)
        if (footer != null) Text(footer, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/**
 * "Exact values": the numbers the preview edits directly (mask geometry, effect points), in a group whose header row
 * (icon, label, chevron; tag `videos.form.exactValues`) opens and closes it. It starts collapsed and stays as the person
 * left it for the rest of the session. iOS twin: VideoExactValues (VideoControls.swift).
 */
@Composable
internal fun VideoExactValues(model: VideosModel, content: @Composable ColumnScope.() -> Unit) {
    val expanded = model.exactValuesExpanded
    val label = stringResource(R.string.videos_form_exact_values)
    VideoFormSection {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .clickable(role = Role.Button) { model.exactValuesExpanded = !expanded }
            .semantics(mergeDescendants = true) {
                if (expanded) collapse { model.exactValuesExpanded = false; true } else expand { model.exactValuesExpanded = true; true }
            }
            .testTag("videos.form.exactValues"), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(Icons.Outlined.Numbers, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(label, Modifier.weight(1f))
            Icon(if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (expanded) content()
    }
}

/**
 * The open form's one host, in every arrangement: it draws the form over [slot] (root coordinates), the empty place the
 * shell's panel, the inspector's Properties or landscape's side column holds for it. So the form keeps one place in the
 * composition and a layout change moves it with its state (values, typing, the eyedropper). [shown] false, or a slot not
 * known yet, parks it: laid out, not placed or read by TalkBack (another inspector tab). [onBack]: Back is the open form's
 * even while it waits parked, never the project behind it, unless Ask Senko's panel has it ([takesBack]).
 */
@Composable
internal fun VideoFormHost(slot: androidx.compose.ui.geometry.Rect?, shown: Boolean, takesBack: Boolean, onBack: () -> Unit, content: @Composable () -> Unit) {
    BackHandler(takesBack, onBack)
    val density = androidx.compose.ui.platform.LocalDensity.current
    var origin by remember { mutableStateOf(androidx.compose.ui.geometry.Offset.Zero) }
    val visible = shown && slot != null
    Box(Modifier.fillMaxSize().onGloballyPositioned { origin = it.positionInRoot() }) {
        // The slot is a physical rect; offset would mirror it in RTL.
        val place = if (slot == null) Modifier else Modifier
            .physicalPosition { androidx.compose.ui.unit.IntOffset((slot.left - origin.x).roundToInt(), (slot.top - origin.y).roundToInt()) }
            .size(with(density) { slot.width.toDp() }, with(density) { slot.height.toDp() })
        // The form reads right after its panel's header, as one unit.
        Box(place.parked(!visible).semantics { isTraversalGroup = true; traversalIndex = 0f }.testTag("videos.form")) {
            CompositionLocalProvider(LocalVideoFormVisible provides visible) { content() }
        }
    }
}

/**
 * While the eyedropper is armed, only the monitor and the open form take taps: any other press (the timeline, the tools,
 * the transport, the bars) ends sampling and goes no further. [origin]: this node's position in root coordinates.
 */
internal fun Modifier.samplingGuard(model: VideosModel, origin: androidx.compose.ui.geometry.Offset, panel: () -> androidx.compose.ui.geometry.Rect?): Modifier =
    pointerInput(model.samplingId != null, origin) {
        if (model.samplingId == null) return@pointerInput
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = androidx.compose.ui.input.pointer.PointerEventPass.Initial)
            val at = down.position + origin
            val allowed = listOfNotNull(model.monitorBounds, panel()).any { it.contains(at) }
            if (allowed || model.samplingId == null) return@awaitEachGesture
            down.consume()
            model.endSampling()
            // The rest of the press is the guard's too.
            do {
                val event = awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial)
                event.changes.forEach { it.consume() }
            } while (event.changes.any { it.pressed })
        }
    }

/**
 * While a command's form is open beside the timeline, only the ruler ([allowed], root coordinates) takes presses there: the
 * clips ignore them, so the form never loses its clip under it. [origin]: this node's position in root coordinates. iOS:
 * `allowsHitTesting(!formOpen)`.
 */
internal fun Modifier.formGuard(active: Boolean, origin: androidx.compose.ui.geometry.Offset, allowed: () -> List<androidx.compose.ui.geometry.Rect>): Modifier =
    pointerInput(active, origin) {
        if (!active) return@pointerInput
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false, pass = androidx.compose.ui.input.pointer.PointerEventPass.Initial)
            if (allowed().any { it.contains(down.position + origin) }) return@awaitEachGesture
            down.consume()
            do {
                val event = awaitPointerEvent(androidx.compose.ui.input.pointer.PointerEventPass.Initial)
                event.changes.forEach { it.consume() }
            } while (event.changes.any { it.pressed })
        }
    }

@Composable internal fun VideoValueRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth().heightIn(min = 40.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f)); Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A full-width, 48 dp row that toggles when any part of it is tapped. */
@Composable internal fun VideoSwitchRow(label: String, checked: Boolean, enabled: Boolean = true, tag: String? = null, change: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(checked, enabled, Role.Switch) { change(it) }.then(if (tag != null) Modifier.testTag(tag) else Modifier),
        verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f).padding(end = 12.dp))
        Switch(checked, onCheckedChange = null, enabled = enabled)
    }
}

/** An empty form's next step (Add effect, Create mask) is at most this wide under its message. */
private val VIDEO_EMPTY_ACTION_MAX = 280.dp

/** Engine field names are identifiers ("newClip", "db"); show sentence-case labels (All editing commands; the engine's
 *  other field names stay English). */
@Composable internal fun videoFieldLabel(name: String): String {
    if (name.contains(' ')) return name
    mapOf("fps" to R.string.videos_raw_field_fps, "db" to R.string.videos_raw_field_db, "relative" to R.string.videos_raw_field_relative,
        "newClip" to R.string.videos_raw_field_new_clip, "fontStyle" to R.string.videos_label_font_style)[name]?.let { return stringResource(it) }
    return videoTitle(name.replace(Regex("([a-z0-9])([A-Z])"), "$1 $2").replace('_', ' '))
}

/** Sentence case for engine labels: "Audio Gain…" reads "Audio gain". Acronyms, words with a capital inside (kHz,
 *  DeEsser) and Hz stay as they are. Mirrored by office_strings.py's video_title (the effect catalog's string keys). */
internal fun videoTitle(raw: String): String = raw.trim('…', '.', ' ').split(' ').filter { it.isNotEmpty() }.mapIndexed { index, word ->
    if (word.length > 1 && (word == word.uppercase() || word.drop(1) != word.drop(1).lowercase() || word == "Hz")) word // l10n-ok: a unit
    else if (index == 0) word.lowercase().replaceFirstChar { it.titlecase() } else word.lowercase()
}.joinToString(" ")

/** An effect name, parameter label or menu option ([role]) from the engine's catalog, in sentence case and translated
 *  under its catalog key (VideoEffectStrings, from src/shared/videos/ui/effects.json); anything the table lacks shows in
 *  English. */
@Composable internal fun videoEffectText(raw: String, role: VideoEffectRole): String {
    val title = videoTitle(raw)
    return VideoEffectStrings.table[VideoEffectStrings.key(title, role)]?.let { stringResource(it) } ?: title
}

/** [videoEffectText] outside composition (History's row labels). */
internal fun videoEffectText(raw: String, role: VideoEffectRole, resources: android.content.res.Resources): String {
    val title = videoTitle(raw)
    return VideoEffectStrings.table[VideoEffectStrings.key(title, role)]?.let(resources::getString) ?: title
}

/** A command's title: the curated table's, else the engine's label in sentence case. */
@Composable internal fun videoCommandTitle(tool: JSONObject): String =
    VideoCommandLabels.table[tool.optString("id")]?.let { stringResource(it.title) } ?: videoTitle(tool.optString("label"))
