package com.usesenko.app.decks

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.automirrored.outlined.Notes
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.DarkMode
import androidx.compose.material.icons.outlined.Draw
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.LayersClear
import androidx.compose.material.icons.outlined.LightMode
import androidx.compose.material.icons.outlined.StopCircle
import com.usesenko.app.decks.office.SlidesGlyphs
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

import android.graphics.BitmapFactory
import androidx.compose.foundation.Image
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import org.json.JSONArray
import org.json.JSONObject
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.delay

@Composable
fun DeckShowView(model: DeckModel) {
    var notes by rememberSaveable { mutableStateOf(!model.reading) }
    val context = LocalContext.current
    LaunchedEffect(model.showURL) { model.showURL?.let { url -> try { context.startActivity(android.content.Intent(android.content.Intent.ACTION_VIEW,android.net.Uri.parse(url))) } catch(e: Exception) { model.error=e.message }; model.showURL = null } }
    var choosing by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { while(model.presenting) { model.show("tick"); delay(80) } }
    DeckDialog(onDismissRequest = { model.show("end") },properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            BoxWithConstraints(Modifier.fillMaxSize().safeDrawingPadding()) {
                val wide = maxWidth > 800.dp
                val availableHeight = maxHeight
                val image = remember(model.showPreview) { model.showPreview?.let { BitmapFactory.decodeByteArray(it,0,it.size)?.asImageBitmap() } }
                val next = remember(model.nextPreview) { model.nextPreview?.let { BitmapFactory.decodeByteArray(it,0,it.size)?.asImageBitmap() } }
                val noteView: @Composable (Modifier) -> Unit = { modifier ->
                    Column(modifier.verticalScroll(rememberScrollState()).padding(SenkoSpace.s16),verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
                        Text(stringResource(R.string.deck_speaker_notes),style = MaterialTheme.typography.titleMedium)
                        Text(model.showState.optString("notes"),style = SenkoType.body)
                        if(next != null) { Text(stringResource(R.string.deck_show_next_slide),style = MaterialTheme.typography.titleMedium); Image(next,stringResource(R.string.deck_show_next_preview),Modifier.fillMaxWidth()) }
                    }
                }
                Column(Modifier.fillMaxSize()) {
                    Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s12),verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                        SenkoActionButton(stringResource(R.string.deck_show_end),Icons.Outlined.StopCircle,{ model.show("end") },SenkoActionKind.Secondary,SenkoActionSize.Compact)
                        Text(model.showState.optString("title"),Modifier.weight(1f).padding(SenkoSpace.s12),maxLines = 1,style = SenkoType.body)
                        val elapsed = model.showState.optDouble("elapsed").toInt().coerceAtLeast(0)
                        Text("%02d:%02d".format(elapsed/60,elapsed%60),Modifier.padding(SenkoSpace.s12),style = SenkoType.body)
                        SenkoActionButton(stringResource(if(notes) R.string.deck_show_hide_notes else R.string.deck_show_notes),Icons.AutoMirrored.Outlined.Notes,{ notes = !notes },SenkoActionKind.Secondary,SenkoActionSize.Compact)
                    }
                    Row(Modifier.weight(1f)) {
                        // style: exception (Camera and media overlays: the slide being shown, on black)
                        BoxWithConstraints(Modifier.weight(1f).fillMaxHeight().background(Color.Black).padding(SenkoSpace.s12)) {
                            if(image != null) {
                                val aspect = image.width.toFloat()/image.height
                                val width = minOf(maxWidth,maxHeight*aspect); val height = width/aspect
                                val scale = with(LocalDensity.current) { width.toPx() } / (model.showState.optJSONArray("slideSize")?.optDouble(0,960.0) ?: 960.0)
                                var points by remember { mutableStateOf(emptyList<Offset>()) }
                                val inkColor = MaterialTheme.colorScheme.primary
                                Box(Modifier.size(width,height).align(androidx.compose.ui.Alignment.Center)
                                    .pointerInput(model.presenterPen) {
                                        if(model.presenterPen) detectDragGestures(onDragStart = { points = listOf(it) },onDragCancel = { points = emptyList() },onDragEnd = {
                                            val values = JSONArray(points.map { JSONArray(listOf(it.x/scale,it.y/scale)) }); points = emptyList(); model.show("ink",params=JSONObject().put("points",values))
                                        }) { event,_ -> if(points.size<2000) points=points+event.position; event.consume() }
                                        else detectTapGestures { point -> model.show("click",params=JSONObject().put("x",point.x/scale).put("y",point.y/scale)) }
                                    }) {
                                    Image(image,stringResource(R.string.deck_show_slide,model.showState.optInt("slide")+1),Modifier.fillMaxSize())
                                    Canvas(Modifier.fillMaxSize()) {
                                        if(model.showState.isNull("blank")) {
                                            val strokes = model.showState.optJSONArray("ink")
                                            val paths = (0 until (strokes?.length() ?: 0)).map { index -> val line=strokes!!.getJSONArray(index); (0 until line.length()).map { val p=line.getJSONArray(it); Offset((p.optDouble(0)*scale).toFloat(),(p.optDouble(1)*scale).toFloat()) } } + listOf(points)
                                            for(line in paths) { val path=Path(); line.firstOrNull()?.let { path.moveTo(it.x,it.y) }; line.drop(1).forEach { path.lineTo(it.x,it.y) }; drawPath(path,inkColor,style=Stroke(maxOf(2f,(2.5*scale).toFloat()))) }
                                        }
                                    }
                                }
                            }
                        }
                        if(wide && notes) noteView(Modifier.width(320.dp).fillMaxHeight())
                    }
                    if(!wide && notes) noteView(Modifier.heightIn(max = availableHeight*0.28f).fillMaxWidth())
                    if(model.showState.optBoolean("ended")) Text(stringResource(R.string.deck_show_ended),Modifier.padding(SenkoSpace.s12),style = SenkoType.body)
                    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(SenkoSpace.s12),horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                        listOf(Triple(R.string.deck_show_previous,"previous",Icons.AutoMirrored.Outlined.ArrowBack),Triple(R.string.deck_show_next,"next",Icons.AutoMirrored.Outlined.ArrowForward),
                            Triple(R.string.deck_show_black_screen,"black",Icons.Outlined.DarkMode),Triple(R.string.deck_show_white_screen,"white",Icons.Outlined.LightMode)).forEach { (label,action,icon) ->
                            SenkoActionButton(stringResource(label),icon,{ model.show(action) },SenkoActionKind.Secondary)
                        }
                        SenkoActionButton(stringResource(if(model.presenterPen) R.string.deck_show_pointer else R.string.deck_canvas_pen),if(model.presenterPen) SlidesGlyphs.Pointer else Icons.Outlined.Draw,
                            { model.presenterPen = !model.presenterPen },SenkoActionKind.Secondary)
                        SenkoActionButton(stringResource(R.string.deck_show_clear_ink),Icons.Outlined.LayersClear,{ model.show("clearInk") },SenkoActionKind.Secondary)
                        SenkoActionButton(stringResource(R.string.deck_all_slides),Icons.Outlined.GridView,{ choosing = true },SenkoActionKind.Secondary)
                    }
                }
            }
        }
    }
    if(choosing) DeckAlertDialog({ choosing = false },stringResource(R.string.deck_show_go_to_slide),null,
        listOf(SenkoDialogAction(stringResource(R.string.office_close),Icons.Outlined.Close) { choosing = false })) {
        Column(Modifier.verticalScroll(rememberScrollState())) { model.state.optJSONObject("document")?.optJSONArray("slides").objects().forEachIndexed { index,slide ->
            // An action row for each slide: a tap goes to it (a button, not a choice).
            SenkoChoiceRow("${index+1}. ${slide.optString("title")}",onClick = { choosing = false; model.show("goto",slide = index) },userContent = true)
        } }
    }
}
