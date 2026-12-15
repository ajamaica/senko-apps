package com.usesenko.app.images.ui

import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCircleTone
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoMenu
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.layout.positionOnScreen
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.Saver
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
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
import com.usesenko.app.images.ImageIdentity
import com.usesenko.app.images.ImagesSampling
import java.util.UUID
import org.json.JSONObject
import org.json.JSONArray
import org.json.JSONTokener
import kotlinx.coroutines.flow.first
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ImagesCommandCatalog(state: ImagesState, model: ImagesModel, prefix: String) {
    var search by remember { mutableStateOf("") }
    var selected by rememberSaveable { mutableStateOf<String?>(null) }
    SenkoSearchField(search, { search = it }, stringResource(R.string.images_search_tools), Modifier.fillMaxWidth())
    state.commands.firstOrNull { it.getString("id") == selected }?.let { command ->
        // No dimming: the form's live preview shows on the canvas above it.
        ModalBottomSheet(onDismissRequest = { if (!state.busy) selected = null },sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            contentColor = MaterialTheme.colorScheme.onSurface, scrimColor = androidx.compose.ui.graphics.Color.Transparent) {
            Column(Modifier.fillMaxWidth().heightIn(max = 680.dp).reportsSheetTop(model).padding(horizontal = 20.dp).navigationBarsPadding()) {
                // The sheet's title in the normal text colour: a muted title reads as disabled.
                Text(commandTitle(command),style = MaterialTheme.typography.titleLarge,color = MaterialTheme.colorScheme.onSurface,
                    fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold,modifier = Modifier.semantics { heading() }.testTag("images.panel.title"))
                ImagesCommandForm(command,model,Modifier.weight(1f,fill = false)) { selected = null }
            }
        }
    }
    val context = LocalContext.current
    val items = state.commands.filter { command ->
        val id = command.getString("id")
        id.startsWith(prefix) && ImagesCommandCatalogRules.listable(command) && ImagesCommandLabels.matches(search, id, command.getString("label"),
            ImagesCommandLabels.titleRes(id)?.let { context.getString(it) })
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
            ImagesListRow(ImagesCommandIcons.icon(ImagesCommandCatalogRules.menu(command), id), commandTitle(command),
                Modifier.testTag("images.command.$id"), reason = if (enabled) null else ImagesCommandCatalogRules.displayReason(command), enabled = enabled, onClick = { selected = id })
        }
    }
}

@Composable
private fun ImagesCommandForm(command: JSONObject, model: ImagesModel, modifier: Modifier = Modifier,
    initialParameters: JSONObject? = null, adjustmentKind: String? = null, onDone: () -> Unit) {
    val id = command.getString("id")
    val fields = remember(id) { ImagesParameter.fields(command.getString("params")) }
    val draftKey = "$id:${initialParameters?.optLong("layer")}"
    fun versionOf(identity: ImageIdentity?) = identity?.let {
        JSONObject().put("project",it.project.toString()).put("session",it.session).put("revision",it.revision).toString()
    }
    var draftVersion by rememberSaveable(draftKey) { mutableStateOf<String?>(versionOf(model.state.value.identity)) }
    val draft = remember(draftVersion) { draftVersion?.let {
        val version = JSONObject(it)
        ImageIdentity(UUID.fromString(version.getString("project")),version.getLong("session"),version.getLong("revision"))
    } }
    val values = rememberSaveable(draftKey,saver = Saver(
        save = { HashMap(it) }, restore = { saved: HashMap<String,String> -> mutableStateMapOf<String,String>().apply { putAll(saved) } }
    )) { mutableStateMapOf<String,String>().apply { initialParameters?.keys()?.forEach { key -> put(key,initialParameters.get(key).toString()) } } }
    val tone = (adjustmentKind ?: id.substringAfterLast('.')).takeIf { it in setOf("curves","levels") }
    val typed = rememberSaveable(draftKey,saver = Saver(
        save = { JSONObject(it.toMap()).toString() },
        restore = { saved: String -> JSONObject(saved).let { json -> mutableStateMapOf<String,Any>().apply { json.keys().forEach { key -> put(key,json.get(key)) } } } }
    )) { mutableStateMapOf<String,Any>().apply { initialParameters?.keys()?.forEach { key -> put(key,initialParameters.get(key)) } } }
    val state by model.state.collectAsState()
    val staleDraft = draft != null && draft != state.identity
    var applying by remember(id) { mutableStateOf(false) }
    var validation by remember(id) { mutableStateOf<String?>(null) }
    // Opening a form commits Move's open transform first: the form (and its preview) work on the committed pixels.
    LaunchedEffect(draftKey) {
        // Adjust's pending dial values land too (one "Adjust" step, or a Done still in flight): the form's own preview
        // replaces theirs.
        if (model.adjustUnsettled) {
            model.commitAdjustAndWait()
            draftVersion = versionOf(model.state.value.identity)
        }
        if (model.state.value.pending == null) return@LaunchedEffect
        model.commitPending()
        model.state.first { it.pending == null && !it.busy }
        draftVersion = versionOf(model.state.value.identity)
    }
    // Live preview on the canvas (a staged render; no history until Apply). On at first for adjustments and filters up
    // to 12 MP (ImagesModel.previewsByDefault); the toggle is there for every command.
    var preview by rememberSaveable(draftKey) { mutableStateOf(ImagesModel.previewsByDefault(id,
        model.state.value.snapshot?.bitmap?.let { it.width * it.height } ?: Int.MAX_VALUE)) }
    DisposableEffect(model) {
        model.commandFormOpen = true
        onDispose { model.commandFormOpen = false; model.formSheetTop = null; model.cancelCommandPreview() }
    }
    /** What Apply runs and the preview renders: the typed values (throws with the field's message when one is invalid). */
    val context = LocalContext.current
    fun parameters(): JSONObject = ImagesParameter.parameters(fields,values) { res,field ->
        context.getString(res,ImagesCommandLabels.labelRes(id,field.key)?.let { context.getString(it) } ?: field.label)
    }.apply {
        if (tone != null) typed.forEach { (key,value) -> put(key,value) }
        initialParameters?.optLong("layer")?.let { put("layer",it) }
    }
    // The parameters to preview, or null for none (Preview off, the form not ready or stale, an invalid value); a change
    // re-renders 200 ms after the last one, so a slider drag renders when it pauses. Apply keeps the staged frame up until
    // the committed revision replaces it (publish clears it then), so the canvas never flashes the original; a failed
    // Apply leaves it showing.
    val previewable = ImagesModel.previewable(id) && command.getBoolean("enabled")
    val previewParams = if (!preview || draft == null || staleDraft || !previewable) null
        else runCatching { parameters().toString() }.getOrNull()
    LaunchedEffect(previewParams, state.identity) {
        if (previewParams == null) { model.cancelCommandPreview(); return@LaunchedEffect }
        kotlinx.coroutines.delay(200)
        model.previewCommand(id, JSONObject(previewParams))
    }
    LaunchedEffect(state.busy,applying) {
        if (applying && !state.busy) {
            applying = false
            if (state.error == null) onDone() else validation = state.error
        }
    }
    Column(modifier) {
    Column(Modifier.weight(1f,fill = false).verticalScroll(rememberScrollState())) {
    if (previewable) {
        val previewLabel = stringResource(R.string.images_preview)
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(preview, role = Role.Switch) { preview = it }
            .testTag("images.panel.preview"), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Visibility, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.primary); Spacer(Modifier.width(8.dp))
            Text(previewLabel, Modifier.weight(1f)); Switch(preview, null)
        }
    }
    if (tone != null) ImagesToneControls(tone,state.document?.optString("mode") ?: "RGB",typed) { key,value ->
        if (value == null) typed.remove(key) else typed[key] = value
    }
    val controls = (if (tone == null) fields else emptyList()).map { it to it.control(id) }
    controls.filter { it.second != ImagesParameterControl.Advanced }.forEach { (field,control) -> ImagesParameterRow(id,field,control,values) }
    val advanced = controls.filter { it.second == ImagesParameterControl.Advanced }
    var advancedOpen by rememberSaveable(draftKey) { mutableStateOf(false) }
    if (advanced.isNotEmpty()) {
        val advancedState = stringResource(if (advancedOpen) R.string.office_expanded else R.string.office_collapsed)
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable { advancedOpen = !advancedOpen }.testTag("images.panel.advanced")
            .semantics { role = Role.Button; stateDescription = advancedState }, verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.Tune, null, Modifier.size(SenkoIconSize.control)); Spacer(Modifier.width(8.dp))
            Text(stringResource(R.string.images_advanced), Modifier.weight(1f))
            Icon(if (advancedOpen) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore, null)
        }
        if (advancedOpen) advanced.forEach { (field,control) -> ImagesParameterRow(id,field,control,values) }
    }
    validation?.let { Text(it,color = MaterialTheme.colorScheme.error) }
    if (staleDraft) Text(stringResource(R.string.images_settings_stale),color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
    Row(Modifier.padding(vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        val apply = stringResource(R.string.images_apply)
        // The form's confirm circle (✓ filled ember) and, as before, a plain ✕.
        SenkoCircleButton(Icons.Outlined.Check, apply, {
            runCatching { parameters() }.onSuccess {
                validation = null; applying = true; model.run(id,it,draft)
            }.onFailure { validation = it.message }
        }, Modifier.testTag("images.panel.apply"), enabled = !state.busy && draft != null && !staleDraft && command.getBoolean("enabled"),
            tone = SenkoCircleTone.EmberDisc)
        SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.images_cancel), onDone, selected = null, enabled = !state.busy,
            modifier = Modifier.testTag("images.panel.cancel"))
    }
    }
}

/** A curated title is looked up in the string resources; a command outside the table keeps the engine's label. */
@Composable
private fun commandTitle(command: JSONObject): String =
    ImagesCommandLabels.titleRes(command.getString("id"))?.let { stringResource(it) } ?: command.getString("label").removeSuffix("...").removeSuffix("…")

@Composable
private fun ImagesParameterRow(command: String, field: ImagesParameter, control: ImagesParameterControl, values: MutableMap<String,String>) {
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ImagesAdjustmentControls(state: ImagesState, model: ImagesModel, layer: JSONObject) {
    val kind = layer.optString("adjustmentKind").takeIf { it.isNotEmpty() } ?: return
    val original = state.commands.firstOrNull { it.getString("id") == "layer.newAdjustmentLayer.$kind" } ?: return
    var seed by rememberSaveable(layer.getLong("id")) { mutableStateOf<String?>(null) }
    ImagesTextAction(stringResource(R.string.images_edit_adjustment, original.getString("label")), Icons.Outlined.Tune, {
        seed = JSONObject(layer.optJSONObject("adjustmentParams")?.toString() ?: "{}").put("layer",layer.getLong("id")).toString()
    })
    seed?.let { parameters ->
        ModalBottomSheet(onDismissRequest = { if (!state.busy) seed = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), scrimColor = androidx.compose.ui.graphics.Color.Transparent) {
            Column(Modifier.fillMaxWidth().heightIn(max = 680.dp).reportsSheetTop(model).padding(horizontal = 20.dp).navigationBarsPadding()) {
                Text(original.getString("label"),style = MaterialTheme.typography.titleLarge)
                val command = JSONObject(original.toString()).put("id","layer.setAdjustment").put("enabled",true)
                ImagesCommandForm(command,model,Modifier.weight(1f,fill = false),JSONObject(parameters),kind) { seed = null }
            }
        }
    }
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

/**
 * Tells the canvas where the command form's sheet starts on screen (this column's top less the sheet's drag handle), so the
 * image and its toolbar fit above it and the live preview isn't hidden under the sheet.
 */
@Composable
private fun Modifier.reportsSheetTop(model: ImagesModel): Modifier {
    val handle = with(LocalDensity.current) { 48.dp.toPx() }
    return onGloballyPositioned { model.formSheetTop = it.positionOnScreen().y - handle }
}
