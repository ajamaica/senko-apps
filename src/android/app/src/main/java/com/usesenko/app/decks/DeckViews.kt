package com.usesenko.app.decks

import com.usesenko.app.ui.components.SenkoCheckbox
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoToolRow
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

import android.graphics.BitmapFactory
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.*
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.*
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.ColorMatrix
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import org.json.JSONObject
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing

/** The view modes and display toggles of Slides' ⋯ > View page; [close] dismisses it. */
@Composable internal fun DeckViewMenuItems(model: DeckModel, close: () -> Unit) {
    // Each view mode (an id) shows the View tab's word for it.
    listOf("Normal" to R.string.deck_tool_normal,"Outline" to R.string.deck_tool_outline,"Sorter" to R.string.deck_tool_sorter, // l10n-ok: view-mode ids
        "Notes page" to R.string.deck_tool_notespage,"Reading" to R.string.deck_tool_reading).forEach { (mode,word) ->
        SenkoMenuItem(stringResource(word), onClick = { close(); model.setView(mode) }) }
    SenkoMenuDivider()
    listOf<Triple<Int,Boolean,(Boolean) -> Unit>>(
        Triple(R.string.deck_tool_gridlines,model.gridlines) { model.gridlines = it },Triple(R.string.deck_tool_guides,model.guides) { model.guides = it },
        Triple(R.string.deck_tool_ruler,model.ruler) { model.ruler = it },Triple(R.string.deck_tool_grayscale,model.grayscale) { model.grayscale = it },
        Triple(R.string.deck_tool_notes,model.showNotes) { model.showNotes = it },Triple(R.string.deck_tool_objects,model.showObjects) { model.showObjects = it },
    ).forEach { (label,checked,set) ->
        SenkoMenuItem(stringResource(label), onClick = { set(!checked) }, trailing = SenkoMenuTrailing.Checkbox(checked))
    }
}
/** The editor's main area for the view mode; [onCanvasTouch] runs when a touch lands on the slide (the root takes the keys back). */
@Composable internal fun DeckMainView(model: DeckModel, modifier: Modifier, onCanvasTouch: () -> Unit = {}) {
    Column(modifier) {
        DeckMasterRail(model)
        if(model.viewMode=="Sorter") SenkoChip(stringResource(R.string.deck_sorter_select),Icons.Outlined.Checklist,model.slideMultiselect,{model.slideMultiselect=!model.slideMultiselect},Modifier.padding(horizontal = SenkoSpace.s20))
        when(model.viewMode) {
            "Sorter" -> LazyVerticalGrid(GridCells.Adaptive(180.dp),Modifier.weight(1f).fillMaxWidth(),contentPadding = PaddingValues(20.dp),horizontalArrangement = Arrangement.spacedBy(20.dp),verticalArrangement = Arrangement.spacedBy(20.dp)) {
                val slides = model.state.optJSONObject("document")?.optJSONArray("slides").objects()
                items(slides.size) { index -> val slide = slides[index]
                    Column {
                        Column(Modifier.clickable { if(model.slideMultiselect) model.toggleSlide(slide.optLong("id")) else {model.command("slide.go",JSONObject().put("index",index)); model.viewMode = "Normal"} }) { DeckThumbnail(model,index); if(model.slideMultiselect) {val selection=model.state.optJSONObject("document")?.optJSONObject("selection")?.optJSONArray("slides");SenkoCheckbox((0 until (selection?.length() ?: 0)).any {selection!!.optLong(it)==slide.optLong("id")},{model.toggleSlide(slide.optLong("id"))})}; Text("${index+1}. ${slide.optString("title")}",maxLines = 2,style = SenkoType.body) }
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                            SenkoActionButton(stringResource(R.string.deck_sorter_move_earlier),Icons.AutoMirrored.Outlined.ArrowBack,{ model.command("slide.move",JSONObject().put("from",index).put("to",index-1)) },
                                SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled = index>0 && !model.busy,dense = true)
                            SenkoActionButton(stringResource(R.string.deck_sorter_move_later),Icons.AutoMirrored.Outlined.ArrowForward,{ model.command("slide.move",JSONObject().put("from",index).put("to",index+1)) },
                                SenkoActionKind.Secondary,SenkoActionSize.Compact,enabled = index+1<slides.size && !model.busy,dense = true)
                        }
                        if(slide.optBoolean("hidden")) Text(stringResource(R.string.deck_hidden),style = MaterialTheme.typography.bodySmall)
                    }
                }
            }
            "Outline" -> {
                LaunchedEffect(model.state.optLong("revision")) { model.refreshOutline() }
                Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(20.dp),verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    model.outline.objects().forEach { slide ->
                        Text("${slide.optInt("index")+1}. ${slide.optString("title")}",style = MaterialTheme.typography.titleMedium)
                        // style: exception (Document and canvas content: an outline line, the slide's own text, tapped to edit it)
                        slide.optJSONArray("items").objects().forEach { item -> TextButton(onClick = { model.outlineText(slide.optInt("index"),item.optLong("id")) },modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) { Text(item.optString("text").ifEmpty { stringResource(R.string.deck_outline_add_text) },Modifier.fillMaxWidth()) } }
                        HorizontalDivider()
                    }
                }
            }
            "Notes page" -> Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp),verticalArrangement = Arrangement.spacedBy(24.dp)) {
                val noteIndex = model.state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0
                DeckThumbnail(model,noteIndex,description = stringResource(R.string.deck_slide_of,noteIndex+1,model.state.optJSONObject("document")?.optJSONArray("slides")?.length() ?: 1))
                SenkoField(stringResource(R.string.deck_speaker_notes),model.draft,{ model.draft = it },singleLine = false,minLines = 8)
                SenkoActionButton(stringResource(R.string.deck_notes_save),Icons.Outlined.Check,{ model.command("slide.notes",JSONObject().put("text",model.draft)) },SenkoActionKind.Primary,enabled = !model.busy)
            }
            else -> DeckCanvas(model, Modifier.weight(1f), onTouch = onCanvasTouch)
        }
        if(model.showNotes && model.viewMode != "Notes page") Row(Modifier.padding(SenkoSpace.s12),verticalAlignment = Alignment.Bottom,horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoField(stringResource(R.string.deck_speaker_notes),model.draft,{ model.draft = it },singleLine = false,maxLines = 4,testTag = "slides.notes",modifier = Modifier.weight(1f))
            SenkoActionButton(stringResource(R.string.deck_save),Icons.Outlined.Check,{ model.command("slide.notes",JSONObject().put("text",model.draft)) },SenkoActionKind.Secondary,SenkoActionSize.Compact)
        }
        if(model.showObjects) Column(Modifier.heightIn(max = 180.dp).verticalScroll(rememberScrollState()).padding(SenkoSpace.s12),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            Text(stringResource(R.string.deck_objects_title),style = MaterialTheme.typography.titleMedium)
            model.state.optJSONObject("slide")?.optJSONArray("shapes").objects().forEach { item -> Row(verticalAlignment = Alignment.CenterVertically) {
                SenkoToolRow(null,item.optString("name").ifEmpty { item.optString("kind") },{ model.command("edit.select",JSONObject().put("ids",org.json.JSONArray(listOf(item.optLong("id")))).put("toggle",model.multiselect)) },
                    Modifier.weight(1f),minHeight = SenkoControl.hitArea)
                val hidden = item.optBoolean("hidden")
                SenkoIconButton(if(hidden) Icons.Outlined.VisibilityOff else Icons.Outlined.Visibility,stringResource(if(hidden) R.string.deck_objects_show else R.string.deck_objects_hide),
                    { model.command("shape.visible",JSONObject().put("id",item.optLong("id")).put("visible",hidden)) },selected = null)
            } }
        }
    }
}
@Composable internal fun DeckThumbnail(model: DeckModel,index: Int,modifier: Modifier = Modifier,description: String? = null) {
    var bytes by remember(index) { mutableStateOf<ByteArray?>(null) }
    LaunchedEffect(index,model.state.optLong("revision")) { try { bytes = model.thumbnail(index) } catch(e: Exception) { model.error = e.message } }
    val bitmap = remember(bytes) { bytes?.let { BitmapFactory.decodeByteArray(it,0,it.size)?.asImageBitmap() } }
    if(bitmap != null) Image(bitmap,description,modifier.fillMaxWidth(),colorFilter = if(model.grayscale) ColorFilter.colorMatrix(ColorMatrix().apply { setToSaturation(0f) }) else null)
    else Box(modifier.fillMaxWidth().aspectRatio(16f/9f),contentAlignment = Alignment.Center) { SenkoSpinner() }
}
@Composable internal fun DeckPreferences(model: DeckModel) {
    val values = remember { JSONObject(model.preferences.toString()) }
    var author by remember { mutableStateOf(values.optString("author")) }
    var grid by remember { mutableIntStateOf(values.optInt("gridSpacing",6)) }
    var offset by remember { mutableIntStateOf(values.optInt("duplicateOffset",12)) }
    var undo by remember { mutableIntStateOf(values.optInt("undoLimit",100)) }
    DeckAlertDialog({ model.showingPreferences = false },stringResource(R.string.deck_prefs_title),null,listOf(
        SenkoDialogAction(stringResource(R.string.deck_cancel),Icons.Outlined.Close) { model.showingPreferences = false },
        SenkoDialogAction(stringResource(R.string.deck_save),Icons.Outlined.Check,SenkoActionKind.Primary) { model.savePreferences(values.put("author",author).put("gridSpacing",grid).put("duplicateOffset",offset).put("undoLimit",undo)) })) {
        Column(Modifier.verticalScroll(rememberScrollState()),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            listOf(R.string.deck_prefs_snap_to_grid to "snapToGrid",R.string.deck_prefs_smart_guides to "smartGuides",R.string.deck_prefs_autocorrect to "autocorrect",R.string.deck_prefs_smart_quotes to "smartQuotes").forEach { (label,key) -> var enabled by remember(key) { mutableStateOf(values.optBoolean(key)) }; DeckSwitch(stringResource(label),enabled) { enabled = it; values.put(key,it) } }
            SenkoField(stringResource(R.string.deck_prefs_comment_author),author,{ author = it.take(120) })
            DeckNumber(R.string.deck_prefs_grid_spacing,grid,1,1000) { grid = it }
            DeckNumber(R.string.deck_prefs_duplicate_offset,offset,0,1000) { offset = it }
            DeckNumber(R.string.deck_prefs_undo_history,undo,10,1000,10) { undo = it }
            Text(stringResource(R.string.deck_prefs_note),style = MaterialTheme.typography.bodySmall)
        }
    }
}
@Composable internal fun DeckAbout(model: DeckModel) {
    val context = LocalContext.current
    DeckAlertDialog({ model.showingAbout = false },stringResource(R.string.deck_about_title),stringResource(R.string.deck_about_powered),
        listOf(SenkoDialogAction(stringResource(R.string.office_close),Icons.Outlined.Close) { model.showingAbout = false })) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            SenkoActionButton("DeckCraft",Icons.AutoMirrored.Outlined.OpenInNew,{ context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse("https://getartcraft.com/apps/deckcraft"))) },SenkoActionKind.Secondary,SenkoActionSize.Compact) // l10n-ok: the engine's name
            SenkoActionButton(stringResource(R.string.deck_about_notices),Icons.AutoMirrored.Outlined.OpenInNew,{ context.startActivity(Intent(Intent.ACTION_VIEW,Uri.parse("https://github.com/storytold/deckcraft/tree/99f845c691382f9d6e38d224cd19b617ac49096d"))) },SenkoActionKind.Secondary,SenkoActionSize.Compact)
        }
    }
}

@Composable internal fun DeckMasterRail(model: DeckModel) {
    val target=model.state.optJSONObject("document")?.optJSONObject("selection")?.optJSONObject("target")?.optString("kind")
    if(target != null && target != "slides") Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal=SenkoSpace.s16),verticalAlignment=Alignment.CenterVertically) {
        // As before 1.0: no gap between the items; the dense compact buttons keep the theme button in view on a phone.
        Text(stringResource(R.string.deck_master_editing),Modifier.padding(SenkoSpace.s8),style=MaterialTheme.typography.titleMedium)
        SenkoActionButton(stringResource(R.string.deck_master_close),Icons.Outlined.Close,{model.command("view.closeMaster")},SenkoActionKind.Secondary,SenkoActionSize.Compact,dense=true)
        model.state.optJSONObject("document")?.optJSONArray("masters").objects().forEach { master ->
            var expanded by remember {mutableStateOf(false)}
            Box {
                SenkoActionButton(master.optString("name").ifEmpty {stringResource(R.string.deck_master_number,master.optInt("index")+1)},Icons.Outlined.ArrowDropDown,{expanded=true},
                    SenkoActionKind.Secondary,SenkoActionSize.Compact,arrangement=SenkoActionArrangement.Forward,dense=true,fullWidth=false)
                SenkoMenu(expanded,{expanded=false},SlidesPopupTags,minWidth=MENU_MIN_WIDTH) {
                    SenkoMenuItem(
                        stringResource(R.string.deck_master_edit),
                        onClick = {expanded=false;model.command("view.slideMaster",JSONObject().put("master",master.optInt("index")))},
                    )
                    master.optJSONArray("layouts").objects().forEach {layout ->
                        SenkoMenuItem(
                            layout.optString("name"),
                            onClick = {expanded=false;model.command("view.slideMaster",JSONObject().put("master",master.optInt("index")).put("layout",layout.optInt("index")))},
                        )
                    }
                }
            }
        }
    }
}
