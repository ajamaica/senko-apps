package com.usesenko.app.decks

import android.graphics.BitmapFactory
import androidx.compose.foundation.*
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.*
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.changedToDownIgnoreConsumed
import androidx.compose.ui.input.pointer.isSecondaryPressed
import com.usesenko.app.decks.office.SlideCanvas
import com.usesenko.app.decks.office.SlideMenuPresses
import com.usesenko.app.decks.office.SlideMenuSelection
import com.usesenko.app.decks.office.SlideSelectionFormat
import com.usesenko.app.decks.office.SlidesCanvasMenu
import com.usesenko.app.decks.office.SlidesCanvasTools
import com.usesenko.app.decks.office.SlidesPathRow
import com.usesenko.app.decks.office.SlidesPathRowPlaceholder
import androidx.compose.ui.layout.onSizeChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.math.roundToInt
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.*
import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.ui.direction.physicalPosition

@Composable
internal fun DeckCanvas(model: DeckModel, modifier: Modifier, onTouch: () -> Unit = {}) {
    var zoom by rememberSaveable { mutableFloatStateOf(1f) }
    var panX by rememberSaveable { mutableFloatStateOf(0f) }
    var panY by rememberSaveable { mutableFloatStateOf(0f) }
    var points by remember { mutableStateOf(emptyList<Offset>()) }
    // The object menu's anchor (slide-box pixels) and whether the press left an object selected; this canvas's presses.
    var menu by remember { mutableStateOf<CanvasMenu?>(null) }
    val menuPresses = remember { SlideMenuPresses() }
    val scope = rememberCoroutineScope()
    // A two-finger pan and pinch in progress: shown on the slide's layer, applied to zoom and pan when the fingers lift.
    var pinch by remember { mutableFloatStateOf(1f) }
    var translation by remember { mutableStateOf(Offset.Zero) }
    // The pinch's focal point, from the slide box's centre when the fingers began (S4 carry; ruling 16).
    var focal by remember { mutableStateOf(Offset.Zero) }
    // How far the pinch in progress moves the slide so that point stays under the fingers: shown live on the layer and
    // added to the pan when they lift (computed once here for both).
    fun focalShiftNow(): Offset {
        val (sx, sy) = SlideCanvas.focalShift(focal.x.toDouble(), focal.y.toDouble(), zoom.toDouble(), SlideCanvas.pinch(zoom.toDouble(), pinch.toDouble()))
        return Offset(sx.toFloat(), sy.toFloat())
    }
    // Read through state so a new lambda never restarts the gesture.
    val touch by rememberUpdatedState(onTouch)
    val bytes = model.gesturePreview ?: model.preview
    val bitmap = remember(bytes) { bytes?.let { BitmapFactory.decodeByteArray(it,0,it.size)?.asImageBitmap() } }
    // The floating control's measured size (with the path row while it shows or is reserved), so the fitted slide keeps
    // clear of it: the band rule (SlideCanvas.toolsBand).
    var tools by remember { mutableStateOf(androidx.compose.ui.geometry.Size(236f, 50f)) }
    val drawingPath = model.state.optJSONObject("canvas")?.optBoolean("drawingFreeform") == true
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val area = androidx.compose.ui.geometry.Size(maxWidth.value, maxHeight.value)
        val band = if (bitmap == null || !model.opened) 0f else SlideCanvas.toolsBand(area, bitmap.width.toFloat() / bitmap.height, tools)
        // Centred below the band, inside its 16 dp margin: the slide box's own coordinates (selectAt, strokes, the menu's
        // anchor) don't change with it.
        BoxWithConstraints(Modifier.fillMaxSize().clipToBounds().padding(top = band.dp).padding(16.dp),contentAlignment = Alignment.Center) {
            if(bitmap != null) {
                val aspect = bitmap.width.toFloat()/bitmap.height
                val width = minOf(maxWidth,maxHeight*aspect)*zoom
                val height = width/aspect
                val slideWidth = model.state.optJSONObject("document")?.optJSONArray("slideSize")?.optDouble(0,960.0) ?: 960.0
                val density = LocalDensity.current
                val pixelScale = with(density) { width.toPx() }/slideWidth
                val color = MaterialTheme.colorScheme.primary
                val tolerance = (with(density) { 24.dp.toPx() } / pixelScale).coerceIn(4.0, 200.0)
                val wheelStep = with(density) { 48.dp.toPx() }
                // The object menu (spec §5.2; rulings 8, 25): the engine selects what's under the press first (unless it is
                // inside a multi-selection), then the menu opens for that selection. A newer press or the menu going away
                // makes a press still waiting stale.
                fun openMenu(at: Offset) {
                    val press = menuPresses.press()
                    menu = null
                    if (pixelScale <= 0) return
                    // Cancelled when the press goes stale: select throws out of its wait, and no menu opens.
                    menuPresses.pending = scope.launch {
                        val kind = SlideMenuSelection.select(model, at.x / pixelScale, at.y / pixelScale, tolerance, live = { press.isCurrent })
                        if (kind != null && press.isCurrent) menu = CanvasMenu(at, kind != SlideSelectionFormat.Kind.NONE)
                    }
                }
                // requiredSize: zoomed past the area, the slide overflows it (centred, clipped) instead of being squeezed back
                // to fit, so pixelScale stays the box's own scale.
                // The pan comes from physical gestures; the parent centres the slide, so absoluteOffset keeps it physical.
                Box(Modifier.absoluteOffset { IntOffset(panX.toInt(), panY.toInt()) }.requiredSize(width, height).testTag("slides.canvas.slide")
                    // A mouse wheel or a trackpad pans the slide (ruling 9); it never draws or selects.
                    .pointerInput(wheelStep) {
                        awaitPointerEventScope {
                            while (true) {
                                val event = awaitPointerEvent()
                                if (event.type != PointerEventType.Scroll) continue
                                val delta = event.changes.fold(Offset.Zero) { sum, change -> sum + change.scrollDelta }
                                panX -= delta.x * wheelStep; panY -= delta.y * wheelStep
                                event.changes.forEach { it.consume() }
                            }
                        }
                    }
                    .pointerInput(model.state, model.touchTool, model.multiselect, pixelScale) {
                        awaitEachGesture {
                            val down = awaitFirstDown(requireUnconsumed = false)
                            // A touch on the slide takes the keys back from a text field (the notes) to the editor root.
                            touch()
                            val select = SlideCanvas.tool(model.touchTool) == SlideCanvas.Tool.SELECT
                            if (currentEvent.buttons.isSecondaryPressed) {
                                if (select) openMenu(down.position) else menuPresses.invalidate()
                                drainGesture()
                                return@awaitEachGesture
                            }
                            // A new press closes the menu and overtakes a menu press still waiting for its selection.
                            menuPresses.invalidate(); menu = null
                            // The stroke in progress: its pointer and type (palm rejection) and the revision it began on.
                            // While a task runs no stroke starts at all (no ink that would vanish); the press can still
                            // open the menu, which waits for the model.
                            var stroke: SlideCanvas.Pointer? = if (model.busy) null else SlideCanvas.pointer(down.type)
                            var strokeId = down.id
                            var revision = model.state.optLong("revision")
                            var gesture = if (stroke == null) emptyList() else listOf(down.position)
                            // Pointers that landed while the stylus drew: palms, ignored until they lift (never a pan).
                            val palms = mutableSetOf<Long>()
                            var transformed = false
                            // The first press moved past the touch slop, lifted, or gave way to another stroke: no long press.
                            var moved = false
                            var last = down.uptimeMillis
                            fun cancelStroke() {
                                stroke = null; gesture = emptyList(); points = emptyList(); model.clearGesturePreview()
                            }
                            fun commitStroke() {
                                val committed = gesture
                                stroke = null; gesture = emptyList(); points = emptyList()
                                if (pixelScale > 0 && committed.isNotEmpty()) model.gesture(committed.map { it.x / pixelScale to it.y / pixelScale }, tolerance, revision)
                                else model.clearGesturePreview()
                            }
                            // A gesture cut short (the input restarting on a new snapshot) leaves no pan or pinch on the layer
                            // and no ink or preview: its stroke and transform are dropped.
                            try { while (true) {
                                // With Select, a press that hasn't moved past the touch slop by the long-press time opens the menu.
                                val waiting = select && !moved && !transformed
                                val event = if (!waiting) awaitPointerEvent()
                                    else withTimeoutOrNull((viewConfiguration.longPressTimeoutMillis - (last - down.uptimeMillis)).coerceAtLeast(1L)) { awaitPointerEvent() }
                                if (event == null) {
                                    cancelStroke()
                                    openMenu(down.position)
                                    drainGesture()
                                    return@awaitEachGesture
                                }
                                last = event.changes.firstOrNull()?.uptimeMillis ?: last
                                // Pointers that land on a stroke: a palm under the stylus is ignored, the stylus replaces a
                                // palm's stroke, a second finger cancels the stroke (it becomes a pan and pinch).
                                event.changes.filter { it.changedToDownIgnoreConsumed() && it.id != down.id }.forEach { change ->
                                    val type = SlideCanvas.pointer(change.type)
                                    val same = event.changes.count { it.pressed && it.id.value !in palms && SlideCanvas.pointer(it.type) == type }
                                    when (SlideCanvas.start(stroke, type, same)) {
                                        SlideCanvas.Start.IGNORE -> palms += change.id.value
                                        SlideCanvas.Start.CANCEL -> cancelStroke()
                                        SlideCanvas.Start.REPLACE, SlideCanvas.Start.TRACK -> if (!transformed && !model.busy) {
                                            cancelStroke()
                                            stroke = type; strokeId = change.id; moved = true
                                            revision = model.state.optLong("revision")
                                            gesture = listOf(change.position)
                                        }
                                    }
                                }
                                // Two fingers pan and pinch together (ruling 9), shown live on the layer and applied once
                                // when they lift, so the slide moving under them never feeds back into their positions.
                                val held = event.changes.filter { it.pressed }
                                val ids = SlideCanvas.panFingers(held.map { it.id.value to SlideCanvas.pointer(it.type) }, palms, stroke == SlideCanvas.Pointer.STYLUS)
                                if (ids.size > 1) {
                                    val pair = PointerEvent(held.filter { it.id.value in ids })
                                    if (!transformed) {
                                        transformed = true; cancelStroke()
                                        // The fingers' midpoint, averaged here: this is the event where the last finger lands,
                                        // and calculateCentroid leaves out a pointer that wasn't down before it.
                                        val centroid = pair.changes.fold(Offset.Zero) { sum, change -> sum + change.position } / pair.changes.size.toFloat()
                                        focal = centroid.let { c -> SlideCanvas.focalOffset(c.x.toDouble(), c.y.toDouble(), size.width.toDouble(), size.height.toDouble()) }
                                            .let { (x, y) -> Offset(x.toFloat(), y.toFloat()) }
                                    }
                                    pinch *= pair.calculateZoom(); translation += pair.calculatePan()
                                }
                                event.changes.firstOrNull { it.id == down.id }?.let { first ->
                                    if (!first.pressed || (first.position - down.position).getDistance() > viewConfiguration.touchSlop) moved = true
                                }
                                val change = event.changes.firstOrNull { it.id == strokeId }
                                if (stroke != null && change != null) {
                                    if (gesture.size < 2000) {
                                        gesture = gesture + change.position; points = gesture
                                        model.previewGesture(gesture.map { it.x / pixelScale to it.y / pixelScale }, tolerance, revision)
                                    }
                                    if (!change.pressed) commitStroke()
                                }
                                event.changes.forEach { it.consume() }
                                if (event.changes.none { it.pressed }) break
                            }
                            if (stroke != null) commitStroke()
                            if (transformed) {
                                val shift = focalShiftNow()
                                zoom = SlideCanvas.pinch(zoom.toDouble(), pinch.toDouble()).toFloat()
                                panX += translation.x + shift.x; panY += translation.y + shift.y
                            }
                            } finally {
                                pinch = 1f; translation = Offset.Zero; focal = Offset.Zero
                                if (stroke != null) { stroke = null; points = emptyList(); model.clearGesturePreview() }
                            }
                        }
                    }
                    // The pan and pinch in progress, about the fingers' point (DeckCanvas applies them when the fingers lift).
                    .graphicsLayer {
                        val scale = (SlideCanvas.pinch(zoom.toDouble(), pinch.toDouble()) / zoom).toFloat()
                        val shift = focalShiftNow()
                        scaleX = scale; scaleY = scale; translationX = translation.x + shift.x; translationY = translation.y + shift.y
                    }) {
                    Image(bitmap,colorFilter = if(model.grayscale) androidx.compose.ui.graphics.ColorFilter.colorMatrix(androidx.compose.ui.graphics.ColorMatrix().apply { setToSaturation(0f) }) else null,contentDescription = stringResource(R.string.deck_canvas_description),modifier = Modifier.fillMaxSize())
                    Canvas(Modifier.fillMaxSize()) {
                        val factor = size.width / slideWidth
                        val canvasState = (model.gestureState ?: model.state).optJSONObject("canvas")
                        val spacing = maxOf(8.0,model.preferences.optDouble("gridSpacing",6.0)*factor).toFloat()
                        if(model.gridlines) { var x=0f; while(x<=size.width) { drawLine(color.copy(alpha=0.15f),Offset(x,0f),Offset(x,size.height)); x+=spacing }; var y=0f; while(y<=size.height) {drawLine(color.copy(alpha=0.15f),Offset(0f,y),Offset(size.width,y));y+=spacing} }
                        if(model.guides) {drawLine(color.copy(alpha=0.5f),Offset(size.width/2,0f),Offset(size.width/2,size.height),pathEffect=androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5f,5f))); drawLine(color.copy(alpha=0.5f),Offset(0f,size.height/2),Offset(size.width,size.height/2),pathEffect=androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5f,5f)))}
                        // The deck's own guides (Edit Guides), dashed like the centre lines; they move through the Move Guide form.
                        if(model.guides) SlideCanvas.guides(model.state.optJSONObject("document")).forEach { guide -> val p=(guide.pos*factor).toFloat();drawLine(color.copy(alpha=0.5f),if(guide.vertical) Offset(p,0f) else Offset(0f,p),if(guide.vertical) Offset(p,size.height) else Offset(size.width,p),pathEffect=androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(5f,5f))) }
                        if(model.ruler) { val paint=android.graphics.Paint().apply { textSize=9.dp.toPx(); setColor(android.graphics.Color.GRAY) }; var x=0f; while(x<=size.width) { drawContext.canvas.nativeCanvas.drawText((x/factor).toInt().toString(),x+8,12.dp.toPx(),paint);x+=maxOf(30f,(72*factor).toFloat()) };var y=0f;while(y<=size.height) {drawContext.canvas.nativeCanvas.drawText((y/factor).toInt().toString(),8f,y+12.dp.toPx(),paint);y+=maxOf(30f,(72*factor).toFloat())} }
                        canvasState?.optJSONArray("guides").objects().forEach { guide -> val p=(guide.optDouble("pos")*factor).toFloat();val from=(guide.optDouble("from")*factor).toFloat();val to=(guide.optDouble("to")*factor).toFloat();drawLine(color,if(guide.optBoolean("vertical")) Offset(p,from) else Offset(from,p),if(guide.optBoolean("vertical")) Offset(p,to) else Offset(to,p)) }
                        canvasState?.optJSONArray("path")?.let { line -> val path=Path();for(i in 0 until line.length()) {val pair=line.getJSONArray(i);val p=Offset((pair.optDouble(0)*factor).toFloat(),(pair.optDouble(1)*factor).toFloat());if(i==0) path.moveTo(p.x,p.y) else path.lineTo(p.x,p.y);drawCircle(color,5.dp.toPx(),p)};drawPath(path,color,style=Stroke(2.dp.toPx())) }
                        val selected = model.state.optJSONObject("document")?.optJSONObject("selection")?.optJSONArray("shapes") ?: JSONArray()
                        (model.gestureState ?: model.state).optJSONObject("slide")?.optJSONArray("shapes").objects().filter { obj -> (0 until selected.length()).any { selected.optLong(it) == obj.optLong("id") } }.forEach { obj ->
                            val handles = obj.optJSONArray("handles") ?: return@forEach
                            fun point(array: JSONArray) = Offset((array.optDouble(0)*factor).toFloat(),(array.optDouble(1)*factor).toFloat())
                            // A near-zero object (a picture on its way in) draws no handles: they'd clump (S4 critique #5).
                            val spots = (0 until handles.length()).map { point(handles.getJSONArray(it)) }
                            if (spots.isNotEmpty() && !SlideCanvas.drawsHandles((spots.maxOf { it.x } - spots.minOf { it.x }).toDp().value, (spots.maxOf { it.y } - spots.minOf { it.y }).toDp().value)) return@forEach
                            if(handles.length() == 8) {
                                val outline = Path().apply { val first = point(handles.getJSONArray(0)); moveTo(first.x,first.y); for(i in listOf(2,4,6)) { val p = point(handles.getJSONArray(i)); lineTo(p.x,p.y) }; close() }
                                drawPath(outline,color,style = Stroke(2.dp.toPx()))
                                for(i in 0 until handles.length()) drawCircle(color,6.dp.toPx(),point(handles.getJSONArray(i)))
                            }
                            obj.optJSONArray("rotationHandle")?.let { drawCircle(color,6.dp.toPx(),point(it)) }
                            obj.optJSONArray("adjustments").objects().forEach { adjustment -> adjustment.optJSONArray("point")?.let { drawCircle(androidx.compose.ui.graphics.Color.Yellow,6.dp.toPx(),point(it)) } }
                        }
                        // The finger trail is drawn only for the ink tools; a Select drag shows the engine preview.
                        if (points.isNotEmpty() && DeckModel.drawsTrail(model.touchTool)) {
                            val highlighter = model.touchTool == "Highlighter"
                            val path = Path().apply {
                                moveTo(points.first().x, points.first().y)
                                points.drop(1).forEach { lineTo(it.x, it.y) }
                            }
                            drawPath(
                                path,
                                color.copy(alpha = if (highlighter) 0.4f else 0.8f),
                                style = Stroke(if (highlighter) 12.dp.toPx() else 2.dp.toPx()),
                            )
                        }
                    }
                    menu?.let { open ->
                        // The press point is physical slide-box coordinates.
                        Box(Modifier.physicalPosition { IntOffset(open.at.x.roundToInt(), open.at.y.roundToInt()) }) {
                            SlidesCanvasMenu(model, open.onObject) { menu = null; menuPresses.invalidate() }
                        }
                    }
                }
            } else Text(stringResource(R.string.deck_canvas_empty))
        }
        if (model.opened) {
            val density = LocalDensity.current
            Column(Modifier.align(Alignment.TopEnd).padding(SlideCanvas.TOOLS_INSET.dp)
                .onSizeChanged { size -> with(density) { tools = androidx.compose.ui.geometry.Size(size.width.toDp().value, size.height.toDp().value) } },
                horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SlidesCanvasTools(model, zoom, onZoom = { step ->
                    zoom = SlideCanvas.zoom(step, zoom.toDouble()).toFloat()
                    if (step == SlideCanvas.Zoom.FIT) { panX = 0f; panY = 0f }
                })
                if (drawingPath) SlidesPathRow(model)
                else if (SlideCanvas.reservesPathRow(SlideCanvas.tool(model.touchTool))) SlidesPathRowPlaceholder(model)
            }
        }
    }
}

/** An open object menu: where it was pressed (slide-box pixels) and whether the press left an object selected. */
private data class CanvasMenu(val at: Offset, val onObject: Boolean)

/** Consumes the rest of a gesture (after its menu opened): nothing under it draws or selects. */
private suspend fun AwaitPointerEventScope.drainGesture() {
    do {
        val event = awaitPointerEvent()
        event.changes.forEach { it.consume() }
    } while (event.changes.any { it.pressed })
}
