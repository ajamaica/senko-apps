package com.usesenko.app.images.ui

import androidx.compose.foundation.layout.Arrangement
import com.usesenko.app.images.ImagesCommandSettings
import com.usesenko.app.ui.components.SenkoMenuButton
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.SenkoSliderRow
import androidx.compose.material.icons.Icons
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.compose.material.icons.outlined.*
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.hypot
import com.usesenko.app.ui.components.SenkoMenuItem

/** Curves' and Levels' controls, on the open [settings]. Apply dispatches one real PhotoCraft adjustment. */
@Composable
fun ImagesToneControls(kind: String, mode: String, settings: ImagesCommandSettings) {
    var channel by settings::toneChannel
    var selected by settings::tonePoint
    val parameters = settings.tone()
    val onChange = settings::setTone
    val channels = when {
        mode.contains("cmyk",true) -> listOf("","cyan","magenta","yellow","black")
        mode.contains("lab",true) -> listOf("","a","b")
        mode.contains("gray",true) -> listOf("")
        else -> listOf("","red","green","blue")
    }
    var menu by remember { mutableStateOf(false) }
    val lightness = stringResource(R.string.images_channel_lightness)
    val composite = stringResource(R.string.images_channel_composite)
    val red = stringResource(R.string.images_channel_red)
    val green = stringResource(R.string.images_channel_green)
    val blue = stringResource(R.string.images_channel_blue)
    fun channelName(key: String) = when (key) {
        "" -> if (mode.contains("lab",true)) lightness else composite
        "red" -> red; "green" -> green; "blue" -> blue
        else -> key.replaceFirstChar(Char::uppercase)
    }
    SenkoMenuButton(stringResource(R.string.images_channel_value,channelName(channel)), Icons.Outlined.Tonality) { close ->
        channels.forEach { key -> SenkoMenuItem(
            channelName(key),
            onClick = { channel = key; selected = 0; close() },
            selected = key == channel,
        ) }
    }
    if (kind == "curves") {
        val key = channel.ifEmpty { "points" }
        val stored = parameters[key] as? JSONArray
        val points = stored?.let { array -> (0 until array.length()).map { array.getJSONArray(it).let { pair -> pair.getDouble(0).toFloat() to pair.getDouble(1).toFloat() } } }
            ?.takeIf { it.size >= 2 } ?: listOf(0f to 0f,255f to 255f)
        val current = selected.coerceIn(points.indices)
        val low = if (current == 0) 0f else (points[current-1].first+1).coerceAtMost(255f)
        val high = if (current == points.lastIndex) 255f else (points[current+1].first-1).coerceAtLeast(low)
        fun write(next: List<Pair<Float,Float>>) { onChange(key,JSONArray(next.map { listOf(it.first.toDouble(),it.second.toDouble()) })) }
        val draft = rememberUpdatedState(points)
        val changed = rememberUpdatedState(onChange)
        val ink = MaterialTheme.colorScheme.onSurface
        val accent = MaterialTheme.colorScheme.primary
        val grid = MaterialTheme.colorScheme.outlineVariant
        val curveDescription = stringResource(R.string.images_curve_points) + "\n" + stringResource(R.string.images_curve_points_hint)
        Canvas(Modifier.fillMaxWidth().height(220.dp).padding(8.dp)
            .semantics { contentDescription = curveDescription }
            .pointerInput(key) {
                var dragging = 0
                detectDragGestures(onDragStart = { position ->
                    val x = position.x / size.width * 255
                    val y = (1-position.y / size.height) * 255
                    dragging = draft.value.indices.minBy { hypot(draft.value[it].first-x,draft.value[it].second-y) }
                    selected = dragging
                }) { event, _ ->
                    event.consume()
                    val next = draft.value.toMutableList()
                    val minimum = if (dragging == 0) 0f else (next[dragging-1].first+1).coerceAtMost(255f)
                    val maximum = if (dragging == next.lastIndex) 255f else (next[dragging+1].first-1).coerceAtLeast(minimum)
                    next[dragging] = (event.position.x/size.width*255).coerceIn(minimum,maximum) to ((1-event.position.y/size.height)*255).coerceIn(0f,255f)
                    changed.value(key,JSONArray(next.map { listOf(it.first.toDouble(),it.second.toDouble()) }))
                }
            }) {
            for (i in 0..4) {
                val f = i/4f
                drawLine(grid,Offset(size.width*f,0f),Offset(size.width*f,size.height))
                drawLine(grid,Offset(0f,size.height*f),Offset(size.width,size.height*f))
            }
            val path = Path()
            ImagesCurveGraph.samples(points).forEachIndexed { index, point ->
                val x = point.first/255*size.width; val y = (1-point.second/255)*size.height
                if (index == 0) path.moveTo(x,y) else path.lineTo(x,y)
            }
            drawPath(path,accent,style = androidx.compose.ui.graphics.drawscope.Stroke(2.dp.toPx()))
            points.forEachIndexed { index, point -> drawCircle(if (index == current) accent else ink,6.dp.toPx(),Offset(point.first/255*size.width,(1-point.second/255)*size.height)) }
        }
        SenkoMenuButton(stringResource(R.string.images_control_point_value,points[current].first.toInt(),points[current].second.toInt()), Icons.Outlined.ShowChart) { close ->
            points.forEachIndexed { index, point ->
                SenkoMenuItem(
                    "${point.first.toInt()} → ${point.second.toInt()}",
                    onClick = { selected = index; close() },
                    selected = index == current,
                )
            }
        }
        ToneNumber(stringResource(R.string.images_tone_input),points[current].first,low..high) { value -> write(points.toMutableList().apply { this[current] = value to this[current].second }) }
        ToneNumber(stringResource(R.string.images_tone_output),points[current].second,0f..255f) { value -> write(points.toMutableList().apply { this[current] = this[current].first to value }) }
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            ImagesTextAction(stringResource(R.string.images_add_point), Icons.Outlined.Add, {
                val interval = (0 until points.lastIndex).maxBy { points[it+1].first-points[it].first }
                if (points[interval+1].first-points[interval].first >= 2) {
                    val next = points.toMutableList()
                    next.add(interval+1,(points[interval].first+points[interval+1].first)/2 to (points[interval].second+points[interval+1].second)/2)
                    write(next); selected = interval+1
                }
            }, enabled = points.size < 19)
            ImagesTextAction(stringResource(R.string.images_remove_point), Icons.Outlined.Remove,
                { write(points.toMutableList().apply { removeAt(current) }); selected = (current-1).coerceAtLeast(0) }, enabled = points.size > 2)
        }
    } else {
        fun level(name: String, fallback: Float): Float = if (channel.isEmpty()) (parameters[name] as? Number)?.toFloat() ?: fallback
            else (parameters[channel] as? JSONObject)?.optDouble(name,fallback.toDouble())?.toFloat() ?: fallback
        fun change(name: String, value: Float) {
            if (channel.isEmpty()) onChange(name,value.toDouble())
            else onChange(channel,JSONObject((parameters[channel] as? JSONObject)?.toString() ?: "{}").put(name,value.toDouble()))
        }
        ToneNumber(stringResource(R.string.images_tone_input_black),level("inBlack",0f),0f..253f) { change("inBlack",it) }
        ToneNumber(stringResource(R.string.images_tone_gamma),level("gamma",1f),0.01f..9.99f) { change("gamma",it) }
        ToneNumber(stringResource(R.string.images_tone_input_white),level("inWhite",255f),2f..255f) { change("inWhite",it) }
        ToneNumber(stringResource(R.string.images_tone_output_black),level("outBlack",0f),0f..255f) { change("outBlack",it) }
        ToneNumber(stringResource(R.string.images_tone_output_white),level("outWhite",255f),0f..255f) { change("outWhite",it) }
    }
    ImagesTextAction(stringResource(R.string.images_reset_channel), Icons.Outlined.RestartAlt, {
        if (kind == "curves") { onChange(channel.ifEmpty { "points" },JSONArray(listOf(listOf(0,0),listOf(255,255)))); selected = 0 }
        else {
            val defaults = mapOf("inBlack" to 0.0,"gamma" to 1.0,"inWhite" to 255.0,"outBlack" to 0.0,"outWhite" to 255.0)
            if (channel.isEmpty()) defaults.forEach { (key,value) -> onChange(key,value) }
            else onChange(channel,JSONObject(defaults))
        }
    })
}

@Composable
private fun ToneNumber(label: String, value: Float, range: ClosedFloatingPointRange<Float>, onChange: (Float) -> Unit) {
    val text = java.text.DecimalFormat("0.##").format(value)
    // A point pinned between its neighbours has no room to move: its value alone.
    // The level's name and value keep their size (16 before: `headline` by the type table, its regular form).
    if (range.endInclusive > range.start) SenkoSliderRow(label, value.coerceIn(range), onChange, range, text, monospacedDigits = true, labelStyle = SenkoType.headlinePlain)
    else Row { Text(label, Modifier.weight(1f), style = SenkoType.headlinePlain); Text(text, style = SenkoType.headlinePlain.copy(fontFeatureSettings = "tnum")) }
}

/** PhotoCraft's natural cubic curve: photocraft-compose::adjust::curve_lut,
 * v0.7.0, MIT OR Apache-2.0. Graph and pixel adjustment use the same LUT shape. */
internal object ImagesCurveGraph {
    fun samples(points: List<Pair<Float,Float>>): List<Pair<Float,Float>> {
        val table = lut(points)
        return (0..256).map { val k = it * 4095 / 256; k/4095f*255 to table[k]*255 }
    }
    fun lut(points: List<Pair<Float,Float>>): FloatArray {
        val sorted = points.filter { it.first.isFinite() && it.second.isFinite() }.map { it.first/255f to it.second/255f }.sortedBy { it.first }
        val p = mutableListOf<Pair<Float,Float>>()
        sorted.forEach { if (p.isEmpty() || kotlin.math.abs(p.last().first-it.first) >= 0.000001f) p.add(it) }
        if (p.size < 2) return FloatArray(4096) { it/4095f }
        val n = p.size; val second = DoubleArray(n); val c = DoubleArray(n); val d = DoubleArray(n)
        for (i in 1 until n-1) {
            val h0 = p[i].first.toDouble()-p[i-1].first.toDouble(); val h1 = p[i+1].first.toDouble()-p[i].first.toDouble()
            val a = h0/6; val denom = (h0+h1)/3-a*c[i-1]
            val rhs = (p[i+1].second.toDouble()-p[i].second.toDouble())/h1-(p[i].second.toDouble()-p[i-1].second.toDouble())/h0
            c[i] = h1/6/denom; d[i] = (rhs-a*d[i-1])/denom
        }
        for (i in n-2 downTo 1) second[i] = d[i]-c[i]*second[i+1]
        return FloatArray(4096) { k ->
            val x = k/4095f
            if (x <= p.first().first) p.first().second.coerceIn(0f,1f)
            else if (x >= p.last().first) p.last().second.coerceIn(0f,1f)
            else {
                val i = (0 until n-1).firstOrNull { x <= p[it+1].first } ?: n-2
                val h = p[i+1].first.toDouble()-p[i].first.toDouble()
                val a = (p[i+1].first.toDouble()-x.toDouble())/h; val b = (x.toDouble()-p[i].first.toDouble())/h
                (a*p[i].second.toDouble()+b*p[i+1].second.toDouble()+((a*a*a-a)*second[i]+(b*b*b-b)*second[i+1])*h*h/6).toFloat().coerceIn(0f,1f)
            }
        }
    }
}
