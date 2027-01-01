package com.usesenko.app.images.ui

import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.ui.platform.LocalFocusManager
import com.usesenko.app.images.ImagesCommandSettings
import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoMenu
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.foundation.clickable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.stateDescription
import com.usesenko.app.R
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ImagesState
import com.usesenko.app.images.ImagesSampling
import org.json.JSONObject
import org.json.JSONArray
import org.json.JSONTokener
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.components.SenkoMenuItem

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ImagesBrushControls(model: ImagesModel) {
    var size by remember { mutableFloatStateOf(model.brushSize) }
    // The model's colour (observable): the canvas eyedropper sets it too.
    val color = ImagesHex.parse(model.brushColor)
    // The model's mode (observable): the wide rail's Brush and Erase tiles switch it too.
    val erase = model.erasing
    var more by rememberSaveable { mutableStateOf(false) }
    var blend by remember { mutableStateOf(model.brushBlend) }
    // Two exclusive modes: the Style segmented control, each segment with its glyph (Brush, eraser).
    SenkoSegmented(listOf(false to stringResource(R.string.images_paint), true to stringResource(R.string.images_erase)), erase, { model.erasing = it },
        Modifier.fillMaxWidth(), optionTag = { isErase -> "images.brush.${if (isErase) "erase" else "paint"}" },
        optionIcon = { isErase -> if (isErase) Icons.Outlined.AutoFixOff else Icons.Outlined.Brush })
    ImagesColorRow(color, allowsAlpha = false, sampling = model.sampling?.id == "brush",
        onSampling = { on -> model.sampling = if (on) ImagesSampling("brush") { model.brushColor = ImagesHex.format(it, alpha = false) } else null }) {
        model.brushColor = ImagesHex.format(it, alpha = false)
    }
    ImagesSliderRow(stringResource(R.string.images_brush_size), size, 1f..500f, "${size.toInt()} px") { size = it; model.brushSize = it }
    BrushNumber(stringResource(R.string.images_hardness), model.brushHardness) { model.brushHardness = it }
    BrushNumber(stringResource(R.string.images_opacity), model.brushOpacity) { model.brushOpacity = it }
    val moreState = stringResource(if (more) R.string.office_expanded else R.string.office_collapsed)
    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { more = !more }.semantics { role = Role.Button; stateDescription = moreState },
        verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.Tune, null, Modifier.size(SenkoIconSize.control)); Spacer(Modifier.width(8.dp))
        Text(stringResource(R.string.images_brush_more), Modifier.weight(1f))
        Icon(if (more) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null)
    }
    if (more) {
        BrushNumber(stringResource(R.string.images_flow), model.brushFlow) { model.brushFlow = it }
        BrushNumber(stringResource(R.string.images_spacing), model.brushSpacing, 0.01f..2f) { model.brushSpacing = it }
        BrushNumber(stringResource(R.string.images_smoothing), model.brushSmoothing) { model.brushSmoothing = it }
        SenkoMenuButton(stringResource(R.string.images_blend_value, ImagesBlendModes.forBrush(blend)?.let { stringResource(it.titleRes) } ?: blend), Icons.Outlined.Layers) { close ->
            ImagesBlendModes.all.filter { it.brush != null }.forEach { mode ->
                SenkoMenuItem(
                    stringResource(mode.titleRes),
                    onClick = { close(); blend = mode.brush!!; model.brushBlend = mode.brush },
                    selected = mode.brush == blend,
                )
            }
        }
    }
    Text(stringResource(R.string.images_brush_hint),style = MaterialTheme.typography.bodySmall)
    ImagesTextAction(stringResource(R.string.images_fill_layer), Icons.Outlined.FormatColorFill, { model.run("edit.fill",JSONObject().put("color",ImagesHex.format(color, alpha = false))) })
}

@Composable
private fun BrushNumber(name:String,initial:Float,range:ClosedFloatingPointRange<Float> = 0f..1f,onChange:(Float)->Unit) {
    var value by remember { mutableFloatStateOf(initial) }
    ImagesSliderRow(name, value, range, "${(value * 100).toInt()}%") { value = it; onChange(it) }
}

/** The engine's commands under [prefix], searched and grouped: a row opens its command's settings in place of the tool's options. */
@Composable
fun ImagesCommandCatalog(state: ImagesState, model: ImagesModel, prefix: String) {
    val search = model.commandSearch
    SenkoSearchField(search, { model.commandSearch = it }, stringResource(R.string.images_search_tools), Modifier.fillMaxWidth())
    val context = LocalContext.current
    val items = state.commands.filter { command ->
        val id = command.getString("id")
        id.startsWith(prefix) && ImagesCommandCatalogRules.listable(command) && ImagesCommandLabels.matches(search, id, command.getString("label"),
            ImagesCommandLabels.titleRes(id)?.let { context.getString(it) })
    }
    // Back from a command's settings: the row it was picked from is in view.
    val reveal = remember { BringIntoViewRequester() }
    val revealed = remember { model.commandToReveal }
    LaunchedEffect(Unit) {
        model.commandToReveal = null
        // Once the list is laid out.
        if (revealed != null) { withFrameNanos {}; reveal.bringIntoView() }
    }
    // Grouped as iOS groups them: a heading per menu path (less what the panel already says), each row the shared list row
    // led by its group's category icon.
    ImagesCommandCatalogRules.groups(items, prefix).forEach { group ->
        if (group.heading.isNotEmpty()) Text(group.heading, Modifier.padding(top = 8.dp, bottom = 2.dp).semantics { heading() },
            style = MaterialTheme.typography.labelMedium, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        group.items.forEach { command ->
            val id = command.getString("id")
            val enabled = command.getBoolean("enabled")
            ImagesListRow(ImagesCommandIcons.icon(ImagesCommandCatalogRules.menu(command), id), imagesCommandTitle(command),
                (if (id == revealed) Modifier.bringIntoViewRequester(reveal) else Modifier).testTag("images.command.$id"),
                reason = if (enabled) null else ImagesCommandCatalogRules.displayReason(command), enabled = enabled, onClick = { model.openCommand(command) })
        }
    }
}

/**
 * A command's settings as the tool panel's content, or the wide inspector's: rows only, because the panel (or the
 * inspector) scrolls them and has their title, Cancel and Apply. What is typed is in [settings], which outlives this view.
 * iOS twin: ImagesCommandForm.swift.
 */
@Composable
internal fun ImagesCommandForm(state: ImagesState, settings: ImagesCommandSettings) = Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
    if (settings.previewable) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(settings.preview, role = Role.Switch, onValueChange = settings::showPreview)
            .testTag("images.panel.preview"), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Visibility, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary); Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.images_preview), Modifier.weight(1f)); Switch(settings.preview, null)
        }
    }
    settings.tone?.let { ImagesToneControls(it, state.document?.optString("mode") ?: "RGB", settings) }
    val controls = (if (settings.tone == null) settings.fields else emptyList()).map { it to it.control(settings.id) }
    controls.filter { it.second != ImagesParameterControl.Advanced }.forEach { (field,control) -> ImagesParameterRow(field,control,settings) }
    val advanced = controls.filter { it.second == ImagesParameterControl.Advanced }
    if (advanced.isNotEmpty()) {
        val open = settings.showsAdvanced
        val advancedState = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { settings.showsAdvanced = !open }.testTag("images.panel.advanced")
            .semantics { role = Role.Button; stateDescription = advancedState }, verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Tune, null, Modifier.size(SenkoIconSize.control)); Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.images_advanced), Modifier.weight(1f))
            Icon(if (open) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null)
        }
        if (open) advanced.forEach { (field,control) -> ImagesParameterRow(field,control,settings) }
    }
    // Apply is in the header, whatever is scrolled: what it refused, or can't do any more, comes into view, and again when
    // it is refused again. Apply ends the typing, so the message has the panel's whole room.
    val stale = settings.isStale(state.identity)
    val message = remember { BringIntoViewRequester() }
    val focus = LocalFocusManager.current
    LaunchedEffect(settings.refusals, stale) {
        if (settings.refusals > 0) focus.clearFocus()
        if (settings.validation != null || stale) { withFrameNanos {}; message.bringIntoView() }
    }
    Column(Modifier.fillMaxWidth().bringIntoViewRequester(message)) {
        settings.validation?.let { Text(it, color = MaterialTheme.colorScheme.error) }
        if (stale) Text(stringResource(R.string.images_settings_stale), color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** A curated title is looked up in the string resources; a command outside the table keeps the engine's label. */
@Composable
internal fun imagesCommandTitle(command: JSONObject): String =
    ImagesCommandLabels.titleRes(command.getString("id"))?.let { stringResource(it) } ?: command.getString("label").removeSuffix("...").removeSuffix("…")

@Composable
private fun ImagesParameterRow(field: ImagesParameter, control: ImagesParameterControl, values: ImagesCommandSettings) {
    val command = values.id
    val label = ImagesCommandLabels.labelRes(command, field.key)?.let { stringResource(it) } ?: field.label
    val value = values[field.key].orEmpty()
    when (control) {
        is ImagesParameterControl.Slider -> {
            // Seeded at the engine default; a value is only sent once the slider moves.
            val current = field.sliderStart(values[field.key], control.range)
            ImagesSliderRow(label, current.toFloat(), control.range.start.toFloat()..control.range.endInclusive.toFloat(),
                sliderValueText(current, control.unit)) { values[field.key] = sliderText(it.toDouble(), control.range, control.step) }
        }
        ImagesParameterControl.Toggle -> {
            val on = values[field.key]?.let { it == "true" } ?: field.defaultBool
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(on, role = Role.Switch) { values[field.key] = it.toString() }
                .testTag("images.panel.param.${field.key}"), verticalAlignment = Alignment.CenterVertically) {
                Text(label, Modifier.weight(1f)); Switch(on, null)
            }
        }
        is ImagesParameterControl.Choice -> {
            var expanded by remember { mutableStateOf(false) }
            Box {
                ImagesTextAction("$label · ${value.ifEmpty { stringResource(R.string.images_default) }}", Icons.Outlined.ArrowDropDown, { expanded = true })
                SenkoMenu(expanded,{ expanded = false }) {
                    (listOf("") + control.options).forEach { option ->
                        SenkoMenuItem(
                            option.ifEmpty { stringResource(R.string.images_default) },
                            onClick = { values[field.key] = option; expanded = false },
                            selected = option == value,
                        )
                    }
                }
            }
        }
        else -> {
            val unit = ImagesCommandLabels.unit(command, field.key)
            SenkoField(label, value, { values[field.key] = it }, trailing = unit?.let { imagesUnit(it) },
                textStyle = if (field.numeric) SenkoType.body.leftToRight() else SenkoType.body,
                keyboardOptions = KeyboardOptions(keyboardType = if (field.numeric) KeyboardType.Decimal else KeyboardType.Text), modifier = Modifier.fillMaxWidth())
        }
    }
}

/** An adjustment layer's own settings, opened as a command's. */
@Composable
fun ImagesAdjustmentControls(state: ImagesState, model: ImagesModel, layer: JSONObject) {
    val kind = layer.optString("adjustmentKind").takeIf { it.isNotEmpty() } ?: return
    val original = state.commands.firstOrNull { it.getString("id") == "layer.newAdjustmentLayer.$kind" } ?: return
    ImagesTextAction(stringResource(R.string.images_edit_adjustment, imagesCommandTitle(original)), Icons.Outlined.Tune, { model.openCommand(original, layer) },
        Modifier.testTag("images.layer.adjustment"), enabled = !state.busy)
}

/** Parser for the engine's human-readable command signatures. Defaults are omitted. */
data class ImagesParameter(val key: String, val descriptor: String) {
    val label get() = generatedLabel(key)
    val boolean get() = descriptor.startsWith("bool")
    val numeric get() = listOf("px","pt","deg","id","int","number","-").any(descriptor::startsWith) || descriptor.firstOrNull()?.isDigit() == true
    val structured get() = listOf("json","object","{","[").any(descriptor::startsWith)
    val options get(): List<String> {
        if (!descriptor.startsWith('"')) return emptyList()
        val values = descriptor.drop(1).substringBefore('"').split('|')
        return values.takeIf { it.size > 1 && it.none { value -> '…' in value } }.orEmpty()
    }
    companion object {
        fun generatedLabel(key: String) = key.replace(Regex("([a-z])([A-Z])"),"$1 $2").replaceFirstChar { it.uppercase() }
        fun fields(spec: String): List<ImagesParameter> {
            val result = mutableListOf<ImagesParameter>()
            var depth = 0; var index = 0
            while (index < spec.length) {
                val c = spec[index]
                if (c == '{') depth++
                if (c == '}') depth--
                if (c == '"') {
                    var end = index+1
                    while (end < spec.length && spec[end] != '"') { if (spec[end] == '\\') end++; end++ }
                    if (depth == 1 && end+1 < spec.length && spec[end+1] == ':') {
                        val key = spec.substring(index+1,end)
                        var stop = end+2; var nested = 0; var quoted = false
                        while (stop < spec.length) {
                            val d = spec[stop]
                            if (d == '"') quoted = !quoted
                            if (!quoted) {
                                if (d == '[' || d == '{') nested++
                                if (d == ']' || d == '}') { if (nested == 0) break; nested-- }
                                if (d == ',' && nested == 0) break
                            }
                            stop++
                        }
                        result += ImagesParameter(key,spec.substring(end+2,stop).trim()); index = stop-1
                    } else index = end
                }
                index++
            }
            return result
        }
        /** [message]: the failure text for a field, from a string resource id (its one argument is the field's label). */
        fun parameters(fields: List<ImagesParameter>, values: Map<String,String>, message: (Int, ImagesParameter) -> String): JSONObject = JSONObject().apply {
            fields.forEach { field ->
                val value = values[field.key]?.trim().orEmpty()
                if (value.isNotEmpty()) put(field.key,when {
                    field.boolean -> { require(value in listOf("true","false")) { message(R.string.images_param_choose_on_off,field) }; value == "true" }
                    field.numeric -> requireNotNull(value.toDoubleOrNull()?.takeIf { it.isFinite() }) { message(R.string.images_param_enter_number,field) }
                    field.structured -> {
                        if (field.descriptor.startsWith('[') && !value.startsWith('[')) JSONArray(value.split(',').map { requireNotNull(it.trim().toDoubleOrNull()?.takeIf { number -> number.isFinite() }) { message(R.string.images_param_comma_numbers,field) } })
                        else {
                            val parser = JSONTokener(value)
                            val parsed = runCatching { parser.nextValue() }.getOrElse { error(message(R.string.images_param_check_structured,field)) }
                            require(parser.nextClean() == '\u0000') { message(R.string.images_param_check_structured,field) }
                            require(!field.descriptor.startsWith('[') || parsed is JSONArray) { message(R.string.images_param_enter_array,field) }
                            require(!(field.descriptor.startsWith('{') || field.descriptor.startsWith("object")) || parsed is JSONObject) { message(R.string.images_param_enter_object,field) }
                            parsed
                        }
                    }
                    else -> value
                })
            }
        }
    }
}
