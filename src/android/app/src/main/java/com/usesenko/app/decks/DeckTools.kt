package com.usesenko.app.decks

import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.theme.SenkoRadius

import com.usesenko.app.ui.theme.SenkoBorder

import android.content.res.Resources
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import com.usesenko.app.R
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import com.usesenko.app.decks.office.SlideCatalogWords
import com.usesenko.app.decks.office.SlideSwatches
import com.usesenko.app.decks.office.rememberSlideCatalogWords
import com.usesenko.app.decks.office.slidesFormatPalette
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.hand
import java.util.Locale
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.ui.direction.leftToRight
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Gradient
import androidx.compose.ui.semantics.role
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSliderRow
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoMenuItem

internal fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }

/** A picker: the Style read-only field ([label] over the chosen option's name and a ▾) opening a menu of [options]. */
@Composable
internal fun DeckChoice(label: String, value: String, options: List<Pair<String,String>>, change: (String) -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        SenkoField(label,options.firstOrNull { it.second == value }?.first ?: stringResource(R.string.office_default),{},readOnly = true,onClick = { expanded = true },
            trailing = { Icon(Icons.Outlined.ArrowDropDown,null,Modifier.padding(end = SenkoSpace.s12).size(SenkoIconSize.large),tint = MaterialTheme.colorScheme.onSurfaceVariant) })
        SenkoMenu(expanded,{ expanded = false },SlidesPopupTags,minWidth = MENU_MIN_WIDTH) {
            options.forEach { (name,id) ->
                SenkoMenuItem(name, onClick = { change(id); expanded = false })
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
internal fun DeckControlForm(model: DeckModel, control: JSONObject, dismiss: () -> Unit) {
    val revision = remember { model.state.optLong("revision") }
    val words = rememberSlideCatalogWords()
    val resources = LocalContext.current.resources
    val messages = remember(resources, LocalConfiguration.current) { DeckFormMessages.of(resources) }
    val fields = control.optJSONArray("fields").objects()
    val values = remember { mutableStateMapOf<String,Any>() }
    val originalValues = remember { mutableMapOf<String,String>() }
    var validation by remember { mutableStateOf<String?>(null) }
    var applying by remember { mutableStateOf(false) }
    var ready by remember { mutableStateOf(false) }
    var currentValuesKnown by remember {mutableStateOf(false)}
    var gradientPresets by remember {mutableStateOf(emptyList<JSONObject>())}
    val stale = model.state.optLong("revision") != revision
    fun options(field: JSONObject): List<Pair<String,String>> {
        val gallery = field.optString("gallery")
        if(field.optString("key") == "option") {
            val animation = control.getString("id").startsWith("animation.")
            val effect = values[if(animation) "effect" else "kind"]?.toString().orEmpty()
            val item = model.catalog.optJSONObject("galleries")?.optJSONArray(if(animation) "animations" else "transitions").objects().firstOrNull { it.optString("id") == effect }
            item?.optJSONArray("options")?.let { list -> return (0 until list.length()).map { words.option(list.getString(it)) to list.getString(it) } }
        }
        val kind = mapOf("entrance" to "entr","emphasis" to "emph","exit" to "exit","motionPath" to "path","media" to "mediacall")[values["class"]?.toString() ?: "entrance"] ?: "entr"
        return DeckFormChoices.of(field,model.catalog.optJSONObject("galleries"),words) { item -> gallery != "animations" || (item as? JSONObject)?.optString("class") == kind }
            .map { it.label to it.id }
    }
    /** What a picked option sends: the gallery's own value for it (an index stays a number), else the option's id. */
    fun picked(field: JSONObject, id: String): Any =
        DeckFormChoices.of(field,model.catalog.optJSONObject("galleries"),words).firstOrNull { it.id == id }?.value ?: id
    LaunchedEffect(values["class"]) {
        fields.firstOrNull {it.optString("gallery")=="animations"}?.let {field -> val choices=options(field);if(choices.none {it.second==values["effect"]?.toString()}) choices.firstOrNull()?.let {values["effect"]=it.second} }
    }
    LaunchedEffect(Unit) {
        fields.forEach { field ->
            val key = field.getString("key")
            val selected = model.state.optJSONObject("document")?.optJSONObject("selection")?.optJSONArray("shapes")
            val shape = model.state.optJSONObject("slide")?.optJSONArray("shapes").objects().firstOrNull { obj -> (0 until (selected?.length() ?: 0)).any { selected!!.optLong(it) == obj.optLong("id") } }
            if(key == "categories" && shape?.optJSONObject("chart") != null) {
                val categories = shape.optJSONObject("chart")?.optJSONArray("categories")
                values[key] = (0 until (categories?.length() ?: 0)).joinToString("\n") { categories!!.optString(it) }
            }
            else if (field.has("default")) values[key] = field.get("default")
            else when(field.optString("type")) {
                // An optional choice starts on Default (nothing is sent for it); any other on its first option.
                "choice" -> if(!field.optBoolean("optional")) options(field).firstOrNull()?.let { values[key] = picked(field,it.second) }
                "gradient" -> values[key] = JSONObject().put("angle",0).put("kind","linear").put("stops",JSONArray().put(JSONArray(listOf(0,"#FFFFFF"))).put(JSONArray(listOf(1,"#C26742"))))
                "series" -> {
                    val selected = model.state.optJSONObject("document")?.optJSONObject("selection")?.optJSONArray("shapes")
                    val shape = model.state.optJSONObject("slide")?.optJSONArray("shapes").objects().firstOrNull { obj -> (0 until (selected?.length() ?: 0)).any { selected!!.optLong(it) == obj.optLong("id") } }
                    values[key] = shape?.optJSONObject("chart")?.optJSONArray("series")?.let { JSONArray(it.toString()) } ?: JSONArray().put(JSONObject().put("name","Series 1").put("values",JSONArray(listOf(10,20,30))))
                }
                "points" -> values[key] = JSONArray().put(JSONArray(listOf(72,72))).put(JSONArray(listOf(300,200)))
            }
        }
    }
    LaunchedEffect(Unit) {
        try {
            val current = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { model.submit { model.query("ui.formValues",JSONObject().put("id",control.getString("id"))) as JSONObject }.get() }
            fields.forEach { field -> val key = field.getString("key"); if(current.has(key) && !current.isNull(key)) values[key] = current.get(key) }
            for(key in listOf("kind","effect")) if(current.has(key)) values[key] = current.get(key)
            if(fields.any {it.optString("type")=="gradient"}) gradientPresets=kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {model.submit {(model.query("ui.gradientPresets",JSONObject().put("id",control.getString("id"))) as JSONArray).objects()}.get()}
            currentValuesKnown=fields.isNotEmpty() && fields.all {current.has(it.getString("key")) && !current.isNull(it.getString("key"))}
            values.forEach { (key,value) -> originalValues[key] = value.toString() }
            ready = true
        } catch(e: Exception) { validation = e.cause?.message ?: e.message }
    }
    LaunchedEffect(model.busy,applying) { if (applying && !model.busy) { applying = false; if (model.error == null) dismiss() } }
    // Office styling (spec §4.4): the Slides chrome palette, the form on its surface, each field on a field card.
    val palette = slidesFormatPalette()
    DeckDialog(onDismissRequest = { if (!model.busy) dismiss() },properties = DialogProperties(usePlatformDefaultWidth = false)) {
      CompositionLocalProvider(LocalOfficeFormatPalette provides palette,LocalContentColor provides palette.ink) {
        Surface(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }.testTag("slides.form"),color = palette.surface,contentColor = palette.ink) {
            // style: exception (System alerts, menus and lists: the control form's own bar, not the presentation's)
            Scaffold(containerColor = palette.surface,contentColor = palette.ink,topBar = { SenkoNavigationBar(title = { Text(words.word(control.getString("label"))) },navigationIcon = {
                SenkoCloseButton(dismiss,Modifier.padding(start = SenkoSpace.s4).testTag("slides.form.cancel"),enabled = !model.busy,description = stringResource(R.string.deck_cancel))
            },actions = {
                val canApply = ready && !model.busy && !stale && model.enabled(control.getString("id"))
                SenkoActionButton(stringResource(R.string.deck_apply),Icons.Outlined.Check,{
                    try { if(currentValuesKnown && fields.all {values[it.getString("key")]?.toString()==originalValues[it.getString("key")]}) dismiss() else {val params = DeckParameters.build(control,values,originalValues,words,messages); validation = null; applying = true; model.command(control.getString("id"),params,revision)} }
                    catch (e: Exception) { validation = e.message }
                },SenkoActionKind.Primary,SenkoActionSize.Compact,enabled = canApply,modifier = Modifier.padding(end = SenkoSpace.s8).testTag("slides.form.apply"))
            }) }) { padding ->
                Column(Modifier.fillMaxSize().padding(padding).imePadding().verticalScroll(rememberScrollState()).padding(SenkoSpace.s16),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                    fields.forEach { field ->
                      Column(Modifier.fillMaxWidth().background(palette.field,RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s12),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                        val key = field.getString("key")
                        val label = words.word(field.getString("label"))
                        Text(label,style = SenkoType.emphasis(SenkoType.body),color = palette.ink)
                        val fieldType = if(key == "option" && options(field).isNotEmpty()) "choice" else field.getString("type")
                        when(fieldType) {
                            "bool" -> DeckChoice(label,values[key]?.toString().orEmpty(), (if(field.optBoolean("optional")) listOf(stringResource(R.string.office_default) to "") else emptyList()) + listOf(stringResource(R.string.office_toggle_on) to "true",stringResource(R.string.office_toggle_off) to "false")) { if(it.isEmpty()) values.remove(key) else values[key] = it == "true" }
                            "choice" -> DeckChoice(label,values[key]?.toString().orEmpty(),(if(field.optBoolean("optional")) listOf(stringResource(R.string.office_default) to "") else emptyList()) + options(field)) { if(it.isEmpty()) values.remove(key) else values[key] = picked(field,it) }
                            "rect","pair" -> {
                                val components = field.optJSONArray("components")
                                val labels = (0 until (components?.length() ?: 0)).map { components!!.getString(it) }
                                val array = values[key] as? JSONArray ?: JSONArray()
                                labels.forEachIndexed { index,name -> DeckInput(name,array.opt(index)?.toString().orEmpty(),true) { next -> val a = JSONArray(array.toString()); while(a.length() <= index) a.put(JSONObject.NULL); a.put(index,next); values[key] = a } }
                            }
                            "slides" -> model.state.optJSONObject("document")?.optJSONArray("slides").objects().forEachIndexed {index,slide ->
                                val selected=values[key] as? JSONArray ?: JSONArray()
                                DeckSwitch("${index+1}. ${slide.optString("title")}",(0 until selected.length()).any {selected.optInt(it)==index}) {on -> val list=(0 until selected.length()).map {selected.optInt(it)}.filter {it!=index}.toMutableList();if(on) list.add(index);values[key]=JSONArray(list)}
                            }
                            "points" -> {
                                val array = values[key] as? JSONArray ?: JSONArray()
                                for(index in 0 until array.length()) {
                                    Text(stringResource(R.string.deck_tools_point,index + 1),style = SenkoType.body)
                                    val point = array.getJSONArray(index)
                                    for(col in 0..1) DeckInput(if(col == 0) "X" else "Y",point.opt(col)?.toString().orEmpty(),true) { next -> val a = JSONArray(array.toString()); a.getJSONArray(index).put(col,next); values[key] = a }
                                    if(array.length() > 2) FormAction(R.string.deck_remove,Icons.Outlined.Delete) { val a = JSONArray(array.toString()); a.remove(index); values[key] = a }
                                }
                                FormAction(R.string.deck_tools_add_point,Icons.Outlined.Add) { val a = JSONArray(array.toString()); a.put(JSONArray(listOf(0,0))); values[key] = a }
                            }
                            "series" -> {
                                val array = values[key] as? JSONArray ?: JSONArray()
                                for(index in 0 until array.length()) {
                                    val row = array.getJSONObject(index)
                                    DeckInput(stringResource(R.string.deck_tools_series_name),row.optString("name")) { next -> val a = JSONArray(array.toString()); a.getJSONObject(index).put("name",next); values[key] = a }
                                    val v = row.opt("values")
                                    val value = if(v is JSONArray) (0 until v.length()).joinToString("\n") { v.opt(it)?.toString().orEmpty() } else v?.toString().orEmpty()
                                    DeckInput(stringResource(R.string.deck_tools_series_values),value) { next -> val a = JSONArray(array.toString()); a.getJSONObject(index).put("values",next); values[key] = a }
                                    FormAction(R.string.deck_tools_remove_series,Icons.Outlined.Delete) { val a = JSONArray(array.toString()); a.remove(index); values[key] = a }
                                }
                                FormAction(R.string.deck_tools_add_series,Icons.Outlined.Add) { val a = JSONArray(array.toString()); a.put(JSONObject().put("name","Series ${a.length()+1}").put("values","")); values[key] = a } // l10n-ok: "Series N" is the new series' name in the document, as on iOS
                            }
                            "color" -> SlidesColorField(values[key]?.toString().orEmpty(),label) { values[key] = it }
                            "gradient" -> {
                                Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {gradientPresets.forEach {preset ->
                                    SenkoActionButton(preset.optString("label"),Icons.Outlined.Gradient,{applying=true;model.command(control.getString("id"),preset.getJSONObject("params"),revision)},
                                        SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled=!model.busy && !stale)
                                }}
                                val gradient = values[key] as? JSONObject ?: JSONObject()
                                DeckInput(stringResource(R.string.deck_tools_angle),gradient.opt("angle")?.toString().orEmpty(),true) { next -> val g = JSONObject(gradient.toString()); g.put("angle",next); values[key] = g }
                                DeckChoice(stringResource(R.string.deck_tools_gradient),gradient.optString("kind"),listOf(R.string.deck_tools_gradient_linear to "linear",R.string.deck_tools_gradient_radial to "radial",R.string.deck_tools_gradient_rectangular to "rectangular",R.string.deck_tools_gradient_shape to "shape").map { (word,kind) -> stringResource(word) to kind }) { next -> val g = JSONObject(gradient.toString()); g.put("kind",next); values[key] = g }
                                DeckSwitch(stringResource(R.string.deck_tools_rotate_with_shape),gradient.optBoolean("rotateWithShape",true)) {next -> values[key]=JSONObject(gradient.toString()).put("rotateWithShape",next)}
                                if(gradient.optString("kind") != "linear") for(index in 0..3) {
                                    val focus=gradient.optJSONArray("focus") ?: JSONArray(listOf(0.5,0.5,0.5,0.5))
                                    DeckInput(stringResource(listOf(R.string.deck_tools_focus_left,R.string.deck_tools_focus_top,R.string.deck_tools_focus_right,R.string.deck_tools_focus_bottom)[index]),focus.opt(index)?.toString().orEmpty(),true) {next -> val g=JSONObject(gradient.toString());val f=JSONArray(focus.toString());f.put(index,next);values[key]=g.put("focus",f)}
                                }
                                val stops = gradient.optJSONArray("stops") ?: JSONArray()
                                for(index in 0 until stops.length()) {
                                    Text(stringResource(R.string.deck_tools_color_stop,index+1),style = SenkoType.body)
                                    for(col in 0..1) DeckInput(stringResource(if(col == 0) R.string.deck_tools_stop_position else R.string.deck_tools_color),stops.getJSONArray(index).opt(col)?.toString().orEmpty(),col == 0) { next -> val g = JSONObject(gradient.toString()); g.getJSONArray("stops").getJSONArray(index).put(col,next); values[key] = g }
                                    if(stops.length() > 2) FormAction(R.string.deck_remove,Icons.Outlined.Delete) { val g = JSONObject(gradient.toString()); g.getJSONArray("stops").remove(index); values[key] = g }
                                }
                                FormAction(R.string.deck_tools_add_color_stop,Icons.Outlined.Add) { val g = JSONObject(gradient.toString()); g.getJSONArray("stops").put(JSONArray(listOf(0.5,"#C26742"))); values[key] = g }
                            }
                            else -> DeckInput(if(field.optBoolean("optional")) stringResource(R.string.deck_tools_optional,label) else label,values[key]?.toString().orEmpty(),field.optString("type") == "number") { values[key] = it }
                        }
                      }
                    }
                    (validation ?: model.error)?.let { Text(slidesMessage(it),color = MaterialTheme.colorScheme.error,style = SenkoType.body) }
                    if(stale) Text(stringResource(R.string.deck_tools_stale),color = palette.secondary,style = SenkoType.body)
                }
            }
        }
      }
    }
}
@Composable
private fun DeckInput(label: String, value: String, numeric: Boolean = false, change: (String) -> Unit) {
    SenkoField(label,value,change,textStyle = if (numeric) SenkoType.body.leftToRight() else SenkoType.body,
        keyboardOptions = KeyboardOptions(keyboardType = if(numeric) KeyboardType.Decimal else KeyboardType.Text),singleLine = numeric)
}

/** A form's add or remove step: a compact secondary Style action. */
@Composable
private fun FormAction(label: Int, icon: androidx.compose.ui.graphics.vector.ImageVector, onClick: () -> Unit) =
    SenkoActionButton(stringResource(label),icon,onClick,SenkoActionKind.Secondary,SenkoActionSize.Compact)

/**
 * The form's failure messages (strings_decks.xml `deck_form_*`; iOS: "Required field: %@", "Enter a number: %@" and the
 * colour hint in DeckTools.swift). [ENGLISH] serves the pure callers and the JVM tests; the form uses [of].
 */
internal class DeckFormMessages(
    val required: (String) -> String, val number: (String) -> String, val color: String,
    val angle: String, val stopPosition: String, val gradientFocus: String,
) {
    companion object {
        val ENGLISH = DeckFormMessages(
            { "Required field: $it" }, { "Enter a number: $it" }, // l10n-ok: the JVM default; the form passes of(resources)
            "Use a hex color such as #C26742 or a theme color such as accent1.", // l10n-ok: the JVM default
            "Angle", "Stop position", "Gradient focus", // l10n-ok: the JVM default
        )

        fun of(resources: Resources) = DeckFormMessages(
            { resources.getString(R.string.deck_form_required, it) }, { resources.getString(R.string.deck_form_number, it) },
            resources.getString(R.string.deck_form_color), resources.getString(R.string.deck_form_angle),
            resources.getString(R.string.deck_form_stop_position), resources.getString(R.string.deck_form_gradient_focus),
        )
    }
}

/**
 * A choice field's options (spec §4.4). A field with a `gallery` offers that gallery's entries from the catalog: objects
 * by their `id` (transitions, animations, layouts, objects) or `name`, a `name` that is a number being an index the
 * command takes as a number (slides, guides, variants, SmartArt shapes); plain strings as they are. A field with both
 * `gallery` and `options` (Design Ideas) offers only the gallery's tokens, each named by the catalog's option name. A
 * field with only `options` offers those. An empty or missing gallery offers nothing. iOS twin: DeckControlForm.options.
 */
internal object DeckFormChoices {
    /** [value] is what the command is sent; [id] tells the options apart in the picker. */
    data class Choice(val label: String, val value: Any) { val id: String get() = value.toString() }

    /** The engine's gallery names that the catalog-name table translates; the deck's own names stay as they are. */
    private val NAMED = setOf("shapes", "transitions", "animations", "tableStyles")
    private val BY_ID = setOf("transitions", "animations", "layouts", "objects")

    fun of(field: JSONObject, galleries: JSONObject?, words: SlideCatalogWords = SlideCatalogWords.ENGLISH, keep: (Any) -> Boolean = { true }): List<Choice> {
        val gallery = field.optString("gallery")
        val options = field.optJSONArray("options")
        val items = if (gallery.isBlank()) options else galleries?.optJSONArray(gallery)
        // A transition name tries its context key first ("Cut (transition)" is not the clipboard's Cut).
        fun name(english: String) = if (gallery !in NAMED) english else if (gallery == "transitions") words.word(english, "transition") else words.word(english)
        return (0 until (items?.length() ?: 0)).mapNotNull { i ->
            val item = items!!.opt(i) ?: return@mapNotNull null
            if (item === JSONObject.NULL || !keep(item)) return@mapNotNull null
            when {
                item is JSONObject -> {
                    val value: Any = item.opt(if (gallery in BY_ID) "id" else "name")?.takeIf { it !== JSONObject.NULL } ?: return@mapNotNull null
                    val shown = (item.opt("label") as? String).orEmpty().ifBlank { item.opt("name")?.toString().orEmpty() }
                    Choice(name(shown), if (value is Number) whole(value) else value.toString())
                }
                // An option token, or a gallery of tokens the field also lists as options: the catalog's word for it.
                gallery.isBlank() || options != null -> Choice(words.option(item.toString()), if (item is Number) whole(item) else item.toString())
                else -> Choice(name(item.toString()), item.toString())
            }
        }
    }

    /** A whole number as a Long (so it is written "3", never "3.0"); any other number as it is. */
    fun whole(number: Number): Number {
        val d = number.toDouble()
        return if (d == Math.rint(d) && Math.abs(d) < 1e15) d.toLong() else number
    }
}

internal object DeckParameters {
    /** [words] names a field and [messages] says what is wrong with it, both in the form's language (English by default). */
    fun build(
        control: JSONObject, values: Map<String,Any>, original: Map<String,String> = emptyMap(),
        words: SlideCatalogWords = SlideCatalogWords.ENGLISH, messages: DeckFormMessages = DeckFormMessages.ENGLISH,
    ): JSONObject {
        val output = JSONObject(control.optJSONObject("params")?.toString() ?: "{}")
        if(control.getString("id") in listOf("shape.effects","shape.fill","design.background")) output.put("_nativeForm",true)
        for(field in control.optJSONArray("fields").objects()) {
            val key = field.getString("key"); val label = words.word(field.getString("label"))
            var value: Any = values[key] ?: ""
            if(control.getString("id") in listOf("shape.line","shape.effects","picture.crop","picture.adjust","table.options","chart.options","transition.timing","animation.timing","animation.options","format.paragraph","format.margins","show.setup","file.properties","media.options") && !key.contains('.') && original[key] == value.toString()) continue
            if(value == "" || value === JSONObject.NULL) {
                if(field.optBoolean("optional")) continue
                require(field.getString("type") in listOf("text","lines","numbers")) { messages.required(label) }
            }
            value = when(field.getString("type")) {
                "number" -> number(value,label,messages)
                // A gallery's index (a slide, a guide, a variant, a SmartArt shape) is sent as the number the engine gave.
                "choice" -> if(value is Number) DeckFormChoices.whole(value) else if(field.optString("valueType") == "number") number(value,label,messages) else value
                "pair","rect","numbers", "slides" -> numbers(value,label,messages)
                "lines" -> JSONArray(value.toString().lines().filter { it.isNotEmpty() })
                "points" -> JSONArray().also { a -> val points = value as JSONArray; for(i in 0 until points.length()) a.put(numbers(points.get(i),label,messages)) }
                "series" -> JSONArray().also { a -> (value as JSONArray).objects().forEach { a.put(JSONObject().put("name",it.optString("name")).put("values",numbers(it.get("values"),label,messages))) } }
                "gradient" -> {
                    val g = JSONObject((value as JSONObject).toString()); g.put("angle",number(g.get("angle"),messages.angle,messages))
                    val stops = g.getJSONArray("stops"); for(i in 0 until stops.length()) { val stop = stops.getJSONArray(i); stop.put(0,number(stop.get(0),messages.stopPosition,messages)); color(stop.getString(1),messages) }; g.optJSONArray("focus")?.let {g.put("focus",numbers(it,messages.gradientFocus,messages))}; g
                }
                "color" -> { color(value.toString(),messages); value }
                else -> value
            }
            val path = key.split('.')
            if(path.size == 2) { val child = output.optJSONObject(path[0]) ?: JSONObject().also { output.put(path[0],it) }; child.put(path[1],value) } else output.put(key,value)
        }
        return output
    }
    private fun number(value: Any, label: String, messages: DeckFormMessages): Double =
        value.toString().trim().toDoubleOrNull()?.takeIf { it.isFinite() } ?: throw IllegalArgumentException(messages.number(label))
    private fun numbers(value: Any, label: String, messages: DeckFormMessages): JSONArray {
        val array = JSONArray()
        if(value is JSONArray) for(i in 0 until value.length()) array.put(number(value.get(i),label,messages))
        else value.toString().split(',', '\n').filter { it.isNotBlank() }.forEach { array.put(number(it,label,messages)) }
        return array
    }
    private fun color(value: String, messages: DeckFormMessages) { require(value.matches(Regex("^(#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?|accent[1-6]|tx[12]|bg[12]|dk[12]|lt[12]|hlink|folHlink)$"))) { messages.color } }
}

/** Which swatch or accent a form colour picks (iOS twin: SlidesColorField.selects). */
internal object SlidesColorChoice {
    private val CODE = Regex("^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$")

    /**
     * A whole `#RRGGBB` or `#RRGGBBAA` code picks the `RRGGBB` swatch case-insensitively (so a Custom… alpha or a
     * lower-case code ticks it too); a partial or malformed code, or a fully transparent one (alpha 00), picks none.
     */
    fun selects(value: String, hex: String): Boolean {
        if (!CODE.matches(value)) return false
        if (value.length == 9 && value.endsWith("00")) return false
        return value.substring(1, 7).uppercase(Locale.ROOT) == hex.uppercase(Locale.ROOT)
    }
    /** Theme accent [n], case-insensitively. */
    fun selects(value: String, accent: Int): Boolean = value.lowercase(Locale.ROOT) == "accent$accent"
}

/**
 * A form's colour (spec §4.4): the Office fill swatches (named for TalkBack) and the six theme accents first, then
 * Custom…, which opens the RGBA sliders and the colour code. No raw hex up front. iOS twin: SlidesColorField.
 */
@OptIn(ExperimentalLayoutApi::class)
// style: exception (Style composition: composes the document swatches, value SenkoChips, SenkoActionButton, SenkoSliderRow and SenkoField; draws no control look of its own)
@Composable private fun SlidesColorField(value: String, label: String, change: (String) -> Unit) {
    var custom by rememberSaveable { mutableStateOf(false) }
    val swatches = remember { SlideSwatches.choices(SlideSwatches.Kind.FILL).filter { it.hex != null } }
    FlowRow(Modifier.fillMaxWidth().testTag("slides.form.color.swatches"),horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
        swatches.forEach { choice ->
            val hex = choice.hex!!
            FormSwatch(hex,stringResource(choice.name),SlidesColorChoice.selects(value,hex)) { change("#$hex") }
        }
        for(n in 1..6) {
            val selected = SlidesColorChoice.selects(value,n)
            SenkoChip(stringResource(R.string.deck_color_accent,n),null,selected,{ change("accent$n") },
                Modifier.hand().semantics { role = Role.RadioButton }.testTag("slides.form.color.accent$n"),value = true)
        }
    }
    val state = stringResource(if(custom) R.string.office_expanded else R.string.office_collapsed)
    SenkoActionButton(stringResource(R.string.deck_color_custom),if(custom) Icons.Outlined.KeyboardArrowUp else Icons.Outlined.KeyboardArrowDown,{ custom = !custom },
        SenkoActionKind.Secondary,arrangement = SenkoActionArrangement.Forward,
        modifier = Modifier.hand().semantics { stateDescription = state }.testTag("slides.form.color.custom"))
    if(custom) {
        val hex = value.removePrefix("#").takeIf { value.startsWith('#') && it.length in listOf(6,8) } ?: "C26742FF"
        val number = hex.toLongOrNull(16) ?: 0xC26742FFL
        val rgba = if(hex.length == 6) (number shl 8) or 255L else number
        val channels = listOf(((rgba shr 24) and 255).toInt(),((rgba shr 16) and 255).toInt(),((rgba shr 8) and 255).toInt(),(rgba and 255).toInt())
        FormColorPreview(channels)
        listOf(R.string.office_color_red,R.string.office_color_green,R.string.office_color_blue,R.string.deck_tools_opacity).forEachIndexed { index,channel ->
            SenkoSliderRow(stringResource(channel),channels[index].toFloat(),{ next -> val updated = channels.toMutableList(); updated[index] = next.toInt(); change(String.format(Locale.ROOT,"#%02X%02X%02X%02X",updated[0],updated[1],updated[2],updated[3])) },
                0f..255f,channels[index].toString())
        }
        val code = stringResource(R.string.deck_color_code)
        SenkoField(code,value,change,modifier = Modifier.semantics { contentDescription = "$label $code" },testTag = "slides.form.color.code")
    }
}

/** One of the form's fill swatches: the document colour [hex] in a 48 dp target, ringed when it is the field's value. */
@Composable
private fun FormSwatch(hex: String, name: String, selected: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(Modifier.size(SenkoControl.hitArea).clip(CircleShape).selectable(selected = selected,role = Role.RadioButton,onClick = onClick).hand()
        .semantics { contentDescription = name }.testTag("slides.form.color.$hex"),contentAlignment = Alignment.Center) {
        // The picker's selection ring (chrome): ember, the strong border.
        if(selected) Box(Modifier.size(42.dp).border(SenkoBorder.strong,colors.primary,CircleShape))
        // style: exception (Document and canvas content: a document colour's swatch with its hairline edge)
        Box(Modifier.size(SenkoIconSize.display).background(Color(("FF$hex").toLong(16)),CircleShape).border(1.dp,colors.outlineVariant,CircleShape))
    }
}

/** The custom colour being made ([channels] red, green, blue, alpha), across the form's width. */
@Composable
private fun FormColorPreview(channels: List<Int>) {
    val swatch = Color(channels[0],channels[1],channels[2],channels[3])
    // Document and canvas content: the colour itself.
    androidx.compose.foundation.Canvas(Modifier.fillMaxWidth().height(36.dp)) { drawRect(swatch) }
}
