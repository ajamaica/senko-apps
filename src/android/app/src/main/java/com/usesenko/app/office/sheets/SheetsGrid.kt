package com.usesenko.app.office.sheets

import android.content.Context
import android.view.accessibility.AccessibilityManager
import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.core.animateDecay
import androidx.compose.animation.core.exponentialDecay
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.key.utf16CodePoint
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEvent
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerType
import androidx.compose.ui.input.pointer.isAltPressed
import androidx.compose.ui.input.pointer.isCtrlPressed
import androidx.compose.ui.input.pointer.isSecondaryPressed
import androidx.compose.ui.input.pointer.isShiftPressed
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.positionChanged
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalViewConfiguration
import androidx.compose.ui.platform.ViewConfiguration
import androidx.compose.ui.unit.DpSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.CollectionItemInfo
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.collectionItemInfo
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.ScrollAxisRange
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.horizontalScrollAxisRange
import androidx.compose.ui.semantics.scrollBy
import androidx.compose.ui.semantics.verticalScrollAxisRange
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import com.usesenko.app.R
import com.usesenko.app.office.core.OfficeShortcuts
import com.usesenko.app.office.editor.OfficeKeys
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.office.sheets.core.SheetRange
import com.usesenko.app.office.sheets.charts.ChartPictures
import com.usesenko.app.office.sheets.charts.SheetChart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlin.math.hypot
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.direction.ReadingDirection

/** The grid's scroll (points into the scrolling pane) and zoom (1 = 100%), kept by the screen. */
@Stable
class SheetScroll {
    var x by mutableDoubleStateOf(0.0)
    var y by mutableDoubleStateOf(0.0)
    var zoom by mutableFloatStateOf(1f)

    /** Where a bottom sheet over the grid starts on screen (pixels; 0: none), so the selection stays above it. */
    var sheetTop by mutableFloatStateOf(0f)

    companion object {
        const val MIN_ZOOM = 0.5f
        const val MAX_ZOOM = 4f
        val STEPS = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 2f, 3f, 4f)
    }
}

/**
 * The spreadsheet grid: a Compose Canvas that draws only the visible cells (SheetPainter), with
 * its own pan, fling and pinch zoom (50–400%) over Double offsets, so a 1,048,576-row sheet scrolls
 * like a short one. The model reads the cells of the visible window plus a tile of margin.
 *
 * Touch (R3 Part 1): a tap selects; a tap on the selection, or a long press, opens [contextMenu] over it; a
 * double tap edits. A range shows round handles at its corners, dragged to grow or shrink it; in fill mode the
 * bottom-right one is the fill handle, and dragging it down or right previews the fill. Tapping or dragging
 * along the headers selects whole columns or rows; the corner selects all. A hardware keyboard moves, types,
 * clears and undoes. With accessibility on, each visible cell and header is a grid node TalkBack reads
 * ("B3, 612.40, formula"), cells offer the menu's actions, and the grid scrolls by TalkBack's scroll actions.
 */
@Composable
fun SheetsGrid(
    model: SheetsModel,
    scroll: SheetScroll,
    focus: FocusRequester,
    modifier: Modifier = Modifier,
    contextMenu: @Composable () -> Unit = {},
) {
    // The grid stays left-to-right in every app language (column A on the left; a sheet's own right-to-left setting
    // is the document's, drawn by the painter). Its drawing, hit tests and offsets are physical; only the context menu
    // it hosts is chrome, so it gets the reading direction back.
    KeepLtr {
        SheetsGridContent(model, scroll, focus, modifier) { ReadingDirection { contextMenu() } }
    }
}

@Composable
private fun SheetsGridContent(
    model: SheetsModel,
    scroll: SheetScroll,
    focus: FocusRequester,
    modifier: Modifier,
    contextMenu: @Composable () -> Unit,
) {
    val density = LocalDensity.current.density
    val painter = remember(density) { SheetPainter(density) }
    val scope = rememberCoroutineScope()
    var size by remember { mutableStateOf(IntSize.Zero) }
    val colors = MaterialTheme.colorScheme
    val chrome = SheetChrome(
        header = colors.surfaceContainerHigh.toArgb(),
        headerText = colors.onSurfaceVariant.toArgb(),
        headerLine = colors.outline.toArgb(),
        selectedHeader = colors.primary.copy(alpha = 0.16f).toArgb(),
        selectedHeaderText = colors.primary.toArgb(),
        selection = SELECTION,
        frozenLine = colors.onSurface.copy(alpha = 0.45f).toArgb(),
        rangeTint = SELECTION_TINT,
        handleRing = colors.surface.toArgb(),
        // Dark mode darkens the sheet itself (SheetPalette): Senko's surface, ink and line tokens.
        palette = SheetPalette(
            dark = ChatColors.isDark,
            surface = colors.surface.toArgb(),
            ink = colors.onSurface.toArgb(),
            line = colors.outline.toArgb(),
        ),
    )
    // style: exception (Document and canvas content: the grid's row and column headers, drawn on the canvas)
    val headerTextSize = with(LocalDensity.current) { 11.sp.toPx() }
    val headerHeight = 24f * density
    var fling by remember { mutableStateOf<Job?>(null) }
    var lastTap by remember { mutableStateOf(Triple(0L, -1, -1)) }
    var pendingMenu by remember { mutableStateOf<Job?>(null) }

    // The pointer (R3 Part 2): the last input was a mouse or trackpad (the square fill handle shows instead of the
    // round ones), the cell under it, its icon, and a header border being dragged (the guide line).
    var mouse by remember { mutableStateOf(false) }
    var hover by remember { mutableStateOf<Pair<Int, Int>?>(null) }
    var icon by remember { mutableStateOf(PointerIcon.Default) }
    var guide by remember { mutableStateOf<SheetPainter.Guide?>(null) }
    val resizeColumnIcon = remember { PointerIcon(android.view.PointerIcon.TYPE_HORIZONTAL_DOUBLE_ARROW) }
    val resizeRowIcon = remember { PointerIcon(android.view.PointerIcon.TYPE_VERTICAL_DOUBLE_ARROW) }
    // Where the grid ends on screen, to know how much of it a bottom sheet covers.
    var gridBottom by remember { mutableFloatStateOf(0f) }

    fun geometry(height: Float = size.height.toFloat()): SheetGeometry {
        val layout = model.layout
        val frozen = layout?.frozen
        val zoom = scroll.zoom.toDouble()
        // Room for the last visible row's number.
        val estimateRows = model.rows.indexAt(scroll.y + size.height / (density * zoom)) + 1
        val digits = maxOf(2, estimateRows.toString().length)
        val headerWidth = (digits * 8f + 14f) * density
        return SheetGeometry(
            rows = model.rows, cols = model.cols,
            frozenRows = frozen?.rows ?: 0, frozenCols = frozen?.cols ?: 0,
            scrollX = scroll.x, scrollY = scroll.y, scale = density * zoom,
            width = size.width.toFloat(), height = height,
            headerWidth = headerWidth, headerHeight = headerHeight,
        )
    }

    /** How far the sheet scrolls (points): past the used range, the selection and every chart, by a screenful and more. */
    fun limits(g: SheetGeometry): Pair<Double, Double> =
        scrollLimits(g, model.rows, model.cols, model.layout?.used, model.selection, model.row, model.col, model.charts)

    fun clamp() {
        val (maxX, maxY) = limits(geometry())
        scroll.x = scroll.x.coerceIn(0.0, maxX)
        scroll.y = scroll.y.coerceIn(0.0, maxY)
    }

    fun scrollByPixels(dx: Float, dy: Float) {
        val scale = density * scroll.zoom
        val rtl = model.layout?.rightToLeft == true
        scroll.x += (if (rtl) -dx else dx) / scale
        scroll.y += dy / scale
        clamp()
    }

    fun zoomAround(focusX: Float, focusY: Float, factor: Float) {
        val g = geometry()
        val old = scroll.zoom
        val next = (old * factor).coerceIn(SheetScroll.MIN_ZOOM, SheetScroll.MAX_ZOOM)
        if (next == old) return
        val rtl = model.layout?.rightToLeft == true
        val fx = (if (rtl) g.width - focusX else focusX) - g.paneX
        val fy = focusY - g.paneY
        val oldScale = density * old
        val newScale = density * next
        scroll.x += fx / oldScale - fx / newScale
        scroll.y += fy / oldScale - fy / newScale
        scroll.zoom = next
        clamp()
    }

    /** A screen point as the geometry reads it (left-to-right: a right-to-left sheet is mirrored). */
    fun logical(position: Offset): Offset =
        if (model.layout?.rightToLeft == true) Offset(size.width - position.x, position.y) else position

    fun hit(position: Offset): Pair<Int, Int>? {
        val p = logical(position)
        return geometry().cellAt(p.x, p.y)
    }

    /** The cell under a dragging finger, over the headers too (read as the first cell shown). */
    fun under(position: Offset): Pair<Int, Int> {
        val g = geometry()
        val p = logical(position)
        return g.rowAt(maxOf(p.y, g.headerHeight)) to g.colAt(maxOf(p.x, g.headerWidth))
    }

    /** A handle under [position]: 0 the start (top-left), 1 the end (bottom-right), the end first. */
    fun handleAt(position: Offset): Int? {
        if (model.editing || model.selection.kind != SheetSelection.Kind.CELLS) return null
        val g = geometry()
        val p = logical(position)
        if (p.x < g.headerWidth || p.y < g.headerHeight) return null
        val (start, end) = handlePoints(g, model.selection.range)
        val reach = HANDLE_TOUCH_DP * density
        fun near(point: FloatArray) = hypot(point[0] - p.x, point[1] - p.y) <= reach
        return when {
            near(end) -> 1
            !model.filling && near(start) -> 0
            else -> null
        }
    }

    /** While a handle or header is dragged near an edge, the sheet scrolls that way. */
    fun edgeScroll(position: Offset) {
        val g = geometry()
        val edge = 32f * density
        val step = 12f * density
        val p = logical(position)
        val dx = when {
            p.x > g.width - edge -> step
            p.x < g.paneX + edge && p.x > g.paneX && scroll.x > 0 -> -step
            else -> 0f
        }
        val dy = when {
            p.y > g.height - edge -> step
            p.y < g.paneY + edge && p.y > g.paneY && scroll.y > 0 -> -step
            else -> 0f
        }
        if (dx != 0f || dy != 0f) scrollByPixels(if (model.layout?.rightToLeft == true) -dx else dx, dy)
    }

    // The sheet's own zoom and the top-left, whenever another sheet shows.
    LaunchedEffect(model.sheetGeneration) {
        scroll.x = 0.0
        scroll.y = 0.0
        scroll.zoom = ((model.layout?.zoom ?: 100) / 100f).coerceIn(SheetScroll.MIN_ZOOM, SheetScroll.MAX_ZOOM)
    }
    // Keep the active cell in view, and above a bottom sheet over the grid (the phone menu or format sheet): with a
    // sheet, the whole cell selection when it fits, its active cell first.
    // A little room above the sheet, so the selection clears its rounded corners.
    val covered = if (scroll.sheetTop > 0f && gridBottom > 0f) {
        (gridBottom - scroll.sheetTop + SHEET_CLEARANCE_DP * density).coerceIn(0f, size.height.toFloat())
    } else {
        0f
    }
    LaunchedEffect(model.row, model.col, size, covered) {
        if (size.width == 0) return@LaunchedEffect
        val height = size.height - covered
        val sel = model.selection
        if (covered > 0f && sel.kind == SheetSelection.Kind.CELLS) {
            val (fx, fy) = geometry(height).reveal(sel.lastRow, sel.lastCol)
            scroll.x = fx
            scroll.y = fy
        }
        val (x, y) = geometry(height).reveal(model.row, model.col)
        scroll.x = x
        scroll.y = y
        clamp()
    }
    // Tell the model which cells show, as whole lines (not every pixel of a scroll).
    LaunchedEffect(model, size) {
        snapshotFlow {
            val g = geometry()
            SheetsModel.Window(g.visibleRows, g.visibleCols, g.frozenRows, g.frozenCols)
        }.distinctUntilChanged().collect { model.show(it) }
    }

    // The marching ants move while a copy is marked; reduced motion keeps the dashed border still.
    val antsPhase = if (model.copied != null && !com.usesenko.app.ui.theme.LocalReduceMotion.current) {
        rememberInfiniteTransition(label = "ants").animateFloat( // l10n-ok: an animation label, never shown
            // style: exception (Motion: the marching ants loop while a copy is marked; ANTS_MS is the loop's period)
            0f, 1f, infiniteRepeatable(tween(ANTS_MS, easing = LinearEasing)), label = "ants", // l10n-ok: an animation label
        )
    } else {
        null
    }

    // R5 wave 2: the sheet's charts, rendered for the screen's scale and appearance, recorded once per display list.
    val dark = ChatColors.isDark
    val zoomStep = remember(scroll.zoom) { Math.round(scroll.zoom * 4f) / 4f }
    LaunchedEffect(model.layout, model.revisionNow, zoomStep, dark, density) { model.renderCharts(density.toDouble() * zoomStep, dark) }
    val shortened = stringResource(R.string.sheets_chart_shortened)
    val unsupportedNote = stringResource(R.string.sheets_chart_unsupported)
    val unsupportedNames = model.charts.filter { it.unsupported }.associate { (it.id to it.unsupportedType) to unsupportedChartName(it.unsupportedType) }
    // Each chart's recording is cached by its display list and made off the main thread: an edit that changes one chart
    // records that chart only, and a scroll replays what is there.
    val chartPictures = remember { ChartPictures() }
    var pictures by remember { mutableStateOf<Map<Long, android.graphics.Picture>>(emptyMap()) }
    // Keyed by the map's identity: comparing display lists item by item on every recomposition would cost as much as drawing.
    val displays = model.chartDisplays
    LaunchedEffect(Identity(displays), shortened) { pictures = chartPictures.update(displays, shortened) }
    /** Where a dragged chart is, relative to where it was (pixels); null while none is dragged. */
    var chartDrag by remember { mutableStateOf<Offset?>(null) }

    /**
     * The chart under a screen point, topmost first: in the pane the point is in, by that pane's mapping, since a chart
     * is drawn (and only shows) in the panes it reaches (R5e M1: a tap on a frozen cell never selects a chart that
     * scrolled underneath it).
     */
    fun chartAt(position: Offset): com.usesenko.app.office.sheets.charts.SheetChart? {
        val g = geometry()
        val p = logical(position)
        val pane = g.paneAt(p.x, p.y) ?: return null
        return model.charts.lastOrNull { c ->
            val r = chartRect(pane.geometry, c)
            p.x >= r[0] && p.x <= r[2] && p.y >= r[1] && p.y <= r[3]
        }
    }

    val accessibility = rememberAccessibilityEnabled()
    val gridLabel = stringResource(R.string.sheets_grid_label)
    /** The square fill handle a pointer drags (at the selection's bottom-right corner), when [p] is on it. */
    fun onPointerHandle(p: Offset): Boolean {
        if (model.editing || model.selection.kind != SheetSelection.Kind.CELLS || !model.editable) return false
        val g = geometry()
        if (p.x < g.headerWidth || p.y < g.headerHeight) return false
        val end = handlePoints(g, model.selection.range).second
        val reach = POINTER_HANDLE_DP * density
        return kotlin.math.abs(end[0] - p.x) <= reach && kotlin.math.abs(end[1] - p.y) <= reach
    }

    /** The resize guide and the new size (points) for a header border dragged to [p]. */
    fun resizeTo(border: SheetGeometry.Border, p: Offset): Pair<SheetPainter.Guide, Double> {
        val g = geometry()
        return when (border) {
            is SheetGeometry.Border.Column -> {
                val left = g.colX(border.col)
                val x = maxOf(left, p.x)
                SheetPainter.Guide(vertical = true, at = x) to ((x - left) / g.scale)
            }
            is SheetGeometry.Border.Row -> {
                val top = g.rowY(border.row)
                val y = maxOf(top, p.y)
                SheetPainter.Guide(vertical = false, at = y) to ((y - top) / g.scale)
            }
        }
    }

    /**
     * A mouse or trackpad press (R3 Part 2, "Pointer"): a secondary click opens the menu over the clicked cell; a drag
     * on a header border resizes the row or column; a drag on the square handle fills (`copy` with Ctrl or Alt held);
     * a click selects, Shift-click extends, and a drag selects a range; a double click edits.
     */
    suspend fun AwaitPointerEventScope.pointerGesture(down: PointerInputChange, first: PointerEvent) {
        val p = logical(down.position)
        val g = geometry()
        focus.requestFocus()
        pendingMenu?.cancel()
        suspend fun AwaitPointerEventScope.drag(onMove: (Offset) -> Unit): Offset {
            var last = down.position
            while (true) {
                val event = awaitPointerEvent()
                val change = event.changes.firstOrNull { it.id == down.id } ?: event.changes.first()
                if (!change.pressed) return last
                last = change.position
                change.consume()
                onMove(change.position)
            }
        }
        // R5 wave 2: a chart under the pointer is selected (a secondary click then opens its menu).
        chartAt(down.position)?.let { chart ->
            model.selectChart(chart.id)
            drag {}
            if (first.buttons.isSecondaryPressed) model.menuOpen = true
            return
        }
        if (model.selectedChart != null) model.selectChart(null)
        if (first.buttons.isSecondaryPressed) {
            hit(down.position)?.let { (r, c) -> if (!model.selection.contains(r, c)) model.select(r, c) }
            drag {}
            model.menuOpen = true
            return
        }
        val border = g.borderAt(p.x, p.y, BORDER_SLOP_DP * density)
        if (border != null && model.editable) {
            val end = drag { guide = resizeTo(border, logical(it)).first }
            guide = null
            val points = resizeTo(border, logical(end)).second
            when (border) {
                is SheetGeometry.Border.Column -> if (kotlin.math.abs(points - model.cols.size(border.col)) >= 0.5) model.resizeColumn(border.col, points)
                is SheetGeometry.Border.Row -> if (kotlin.math.abs(points - model.rows.size(border.row)) >= 0.5) model.resizeRow(border.row, points)
            }
            return
        }
        if (onPointerHandle(p)) {
            val source = model.selection.range
            var copy = first.keyboardModifiers.isCtrlPressed || first.keyboardModifiers.isAltPressed
            var last = down.position
            while (true) {
                val event = awaitPointerEvent()
                val change = event.changes.firstOrNull { it.id == down.id } ?: event.changes.first()
                copy = event.keyboardModifiers.isCtrlPressed || event.keyboardModifiers.isAltPressed
                if (!change.pressed) break
                last = change.position
                change.consume()
                edgeScroll(change.position)
                val (r, c) = under(change.position)
                model.fillPreview = SheetSelection.fillTarget(source, r, c)
            }
            val target = model.fillPreview ?: under(last).let { (r, c) -> SheetSelection.fillTarget(source, r, c) }
            model.fillPreview = null
            target?.let { model.fill(it, if (copy) "copy" else "series") }
            return
        }
        when (val header = g.headerAt(p.x, p.y)) {
            SheetGeometry.Header.Corner -> { model.selectAll(); drag {}; return }
            is SheetGeometry.Header.Column -> {
                val from = if (first.keyboardModifiers.isShiftPressed && model.selection.kind == SheetSelection.Kind.COLUMNS) model.selection.col else header.col
                model.drag(SheetSelection.columns(from, header.col))
                drag { edgeScroll(it); model.drag(SheetSelection.columns(from, under(it).second)) }
                model.settle()
                return
            }
            is SheetGeometry.Header.Row -> {
                val from = if (first.keyboardModifiers.isShiftPressed && model.selection.kind == SheetSelection.Kind.ROWS) model.selection.row else header.row
                model.drag(SheetSelection.rows(from, header.row))
                drag { edgeScroll(it); model.drag(SheetSelection.rows(from, under(it).first)) }
                model.settle()
                return
            }
            null -> {}
        }
        val (r, c) = hit(down.position) ?: return
        if (model.filling) model.endFill()
        if (model.moving) {
            val source = model.moveSource
            if (!SheetTools.holds(source, r, c)) {
                model.endMoving()
            } else {
                drag { edgeScroll(it); val (dr, dc) = under(it); model.fillPreview = SheetTools.moveTarget(source, r, c, dr, dc) }
                val target = model.fillPreview
                model.fillPreview = null
                if (target != null) model.moveCells(source, target.row, target.col) else model.endMoving()
                return
            }
        }
        if (first.keyboardModifiers.isShiftPressed) {
            model.extendTo(r, c)
            val anchor = model.selection
            drag { val (dr, dc) = under(it); edgeScroll(it); model.drag(anchor.extendedTo(dr, dc)) }
            model.settle()
            return
        }
        val (time, lr, lc) = lastTap
        val target = model.cells.mergeAt(r, c)?.let { it.row to it.col } ?: (r to c)
        if (down.uptimeMillis - time < viewConfiguration.doubleTapTimeoutMillis && lr == target.first && lc == target.second) {
            lastTap = Triple(0L, -1, -1)
            model.select(r, c)
            model.beginEdit()
            drag {}
            return
        }
        lastTap = Triple(down.uptimeMillis, target.first, target.second)
        model.select(r, c)
        val anchor = model.selection
        var moved = false
        drag {
            val (dr, dc) = under(it)
            if (!moved && dr == anchor.row && dc == anchor.col) return@drag
            moved = true
            edgeScroll(it)
            model.drag(anchor.extendedTo(dr, dc))
        }
        if (moved) model.settle()
    }

    /** What the pointer is over while no button is down: the cell (highlighted) and the icon. */
    fun hovering(position: Offset) {
        val p = logical(position)
        val g = geometry()
        val border = if (model.editable) g.borderAt(p.x, p.y, BORDER_SLOP_DP * density) else null
        icon = when {
            border is SheetGeometry.Border.Column -> resizeColumnIcon
            border is SheetGeometry.Border.Row -> resizeRowIcon
            onPointerHandle(p) -> PointerIcon.Crosshair
            else -> PointerIcon.Default
        }
        hover = g.cellAt(p.x, p.y)
    }

    Box(
        modifier
            .onSizeChanged { size = it }
            .onGloballyPositioned { gridBottom = it.localToScreen(Offset(0f, it.size.height.toFloat())).y }
            .semantics {
                contentDescription = gridLabel
                collectionInfo = CollectionInfo(SheetAxis.MAX_ROWS, SheetAxis.MAX_COLS)
                // TalkBack's scroll actions page the sheet (review R2c M8).
                horizontalScrollAxisRange = ScrollAxisRange(
                    value = { scroll.x.toFloat() },
                    maxValue = { if (size.width == 0) 0f else limits(geometry()).first.toFloat() },
                    reverseScrolling = model.layout?.rightToLeft == true,
                )
                verticalScrollAxisRange = ScrollAxisRange(
                    value = { scroll.y.toFloat() },
                    maxValue = { if (size.width == 0) 0f else limits(geometry()).second.toFloat() },
                )
                scrollBy { x, y ->
                    scrollByPixels(x, y)
                    true
                }
            }
            .testTag("sheets.grid")
            .focusRequester(focus)
            .focusable()
            .onKeyEvent { event -> event.type == KeyEventType.KeyDown && handleKey(model, event) }
            .pointerHoverIcon(icon)
            // Hover and the wheel (no button down): the cell under a mouse is highlighted, the wheel scrolls.
            .pointerInput(model) {
                awaitPointerEventScope {
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull() ?: continue
                        if (event.type == PointerEventType.Scroll) {
                            val step = WHEEL_STEP_DP * density
                            scrollByPixels(change.scrollDelta.x * step, change.scrollDelta.y * step)
                            change.consume()
                            continue
                        }
                        if (change.type != PointerType.Mouse) continue
                        mouse = true
                        when (event.type) {
                            PointerEventType.Exit -> { hover = null; icon = PointerIcon.Default }
                            PointerEventType.Move, PointerEventType.Enter -> if (!change.pressed) hovering(change.position)
                            else -> {}
                        }
                    }
                }
            }
            .pointerInput(model) {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    fling?.cancel()
                    if (down.type == PointerType.Mouse) {
                        mouse = true
                        hover = null
                        pointerGesture(down, currentEvent)
                        return@awaitEachGesture
                    }
                    mouse = false
                    val tracker = VelocityTracker()
                    tracker.addPosition(down.uptimeMillis, down.position)
                    // R5 wave 2: a finger on the selected chart drags it (chart.move on release); on another chart, a tap
                    // selects it.
                    val chartDown = chartAt(down.position)
                    val movingChart = chartDown?.takeIf { it.id != null && it.id == model.selectedChart && model.editable }
                    // Move mode: a drag that starts on the selection moves its cells.
                    val moveSource = if (model.moving && chartDown == null) model.moveSource else null
                    val moveGrab = moveSource?.let { source -> hit(down.position)?.takeIf { (r, c) -> SheetTools.holds(source, r, c) } }
                    val handle = if (chartDown != null || moveGrab != null) null else handleAt(down.position)
                    val header = logical(down.position).let { geometry().headerAt(it.x, it.y) }
                    // The selection's corner that stays put while a handle moves.
                    val sel = model.selection
                    val fixed = if (handle == 0) sel.lastRow to sel.lastCol else sel.range.row to sel.range.col
                    var moving = false
                    var travelled = 0f
                    var pinched = false
                    var longPressed = false
                    var dragging = false
                    val longPressAt = down.uptimeMillis + viewConfiguration.longPressTimeoutMillis
                    var now = down.uptimeMillis

                    /** Selection by headers: whole columns or rows from where the finger went down. */
                    fun headerTo(position: Offset) {
                        val p = logical(position)
                        val g = geometry()
                        when (header) {
                            is SheetGeometry.Header.Column -> model.drag(SheetSelection.columns(header.col, g.colAt(maxOf(p.x, g.headerWidth))))
                            is SheetGeometry.Header.Row -> model.drag(SheetSelection.rows(header.row, g.rowAt(maxOf(p.y, g.headerHeight))))
                            else -> {}
                        }
                    }

                    if (header != null) {
                        when (header) {
                            SheetGeometry.Header.Corner -> model.selectAll()
                            else -> headerTo(down.position)
                        }
                        focus.requestFocus()
                    }
                    while (true) {
                        val event = if (!moving && !longPressed && header == null && handle == null && moveGrab == null) {
                            withTimeoutOrNull(maxOf(1L, longPressAt - now)) { awaitPointerEvent() }
                        } else {
                            awaitPointerEvent()
                        }
                        if (event == null) {
                            // A long press: the menu, over the selection (the pressed cell first, unless it's in it), or a
                            // chart's menu over the chart.
                            longPressed = true
                            pendingMenu?.cancel()
                            if (chartDown != null) {
                                model.selectChart(chartDown.id)
                            } else {
                                if (model.selectedChart != null) model.selectChart(null)
                                hit(down.position)?.let { (r, c) -> if (!model.selection.contains(r, c)) model.select(r, c) }
                            }
                            focus.requestFocus()
                            model.menuOpen = true
                            continue
                        }
                        val primary = event.changes.firstOrNull { it.id == down.id }
                        now = primary?.uptimeMillis ?: now
                        val pressed = event.changes.count { it.pressed }
                        if (pressed == 0) break
                        if (longPressed) {
                            event.changes.forEach { it.consume() }
                            continue
                        }
                        val pan = event.calculatePan()
                        val zoom = event.calculateZoom()
                        if (!moving) {
                            travelled += hypot(pan.x, pan.y)
                            if (pressed > 1 || travelled > viewConfiguration.touchSlop) moving = true
                        }
                        if (moving && pressed == 1 && primary != null && movingChart != null) {
                            dragging = true
                            primary.consume()
                            val d = primary.position - down.position
                            chartDrag = if (model.layout?.rightToLeft == true) Offset(-d.x, d.y) else d
                            continue
                        }
                        if (moving && pressed == 1 && primary != null && moveSource != null && moveGrab != null) {
                            dragging = true
                            primary.consume()
                            edgeScroll(primary.position)
                            val (r, c) = under(primary.position)
                            model.fillPreview = SheetTools.moveTarget(moveSource, moveGrab.first, moveGrab.second, r, c)
                            continue
                        }
                        if (moving && pressed == 1 && primary != null && (handle != null || (header != null && header != SheetGeometry.Header.Corner))) {
                            // Dragging a handle or along the headers selects; it never pans.
                            dragging = true
                            primary.consume()
                            edgeScroll(primary.position)
                            if (header != null) {
                                headerTo(primary.position)
                            } else if (handle == 1 && model.filling) {
                                val (r, c) = under(primary.position)
                                model.fillPreview = SheetSelection.fillTarget(sel.range, r, c)
                            } else {
                                val (r, c) = under(primary.position)
                                val top = minOf(fixed.first, r)
                                val left = minOf(fixed.second, c)
                                model.drag(SheetSelection.between(fixed.first, fixed.second, r, c, top, left))
                            }
                            continue
                        }
                        if (moving) {
                            if (pressed > 1) {
                                pinched = true
                                if (zoom != 1f) {
                                    val c = event.calculateCentroid()
                                    zoomAround(c.x, c.y, zoom)
                                }
                            }
                            scrollByPixels(-pan.x, -pan.y)
                            event.changes.forEach { if (it.positionChanged()) it.consume() }
                        }
                        primary?.let { tracker.addPosition(it.uptimeMillis, it.position) }
                    }
                    when {
                        longPressed -> {}
                        dragging && movingChart != null -> {
                            val d = chartDrag
                            chartDrag = null
                            if (d != null) {
                                // The chart's new top-left corner, as a cell: chart.move puts it there.
                                val g = geometry()
                                val r = chartRect(g, movingChart)
                                val target = g.cellAt(maxOf(g.headerWidth, r[0] + d.x), maxOf(g.headerHeight, r[1] + d.y))
                                if (target != null && (target.first != movingChart.anchor.row || target.second != movingChart.anchor.col)) {
                                    model.moveChart(target.first, target.second)
                                }
                            }
                        }
                        dragging && moveSource != null && moveGrab != null -> {
                            val target = model.fillPreview
                            model.fillPreview = null
                            if (target != null) model.moveCells(moveSource, target.row, target.col) else model.endMoving()
                        }
                        dragging -> {
                            if (handle == 1 && model.filling) {
                                model.fillPreview?.let(model::fill)
                                model.fillPreview = null
                            } else {
                                model.settle()
                            }
                        }
                        header != null -> if (header != SheetGeometry.Header.Corner) model.settle()
                        moving && !pinched -> {
                            val v = tracker.calculateVelocity()
                            val speed = hypot(v.x, v.y)
                            if (speed > 50f) {
                                val ux = v.x / speed
                                val uy = v.y / speed
                                fling = scope.launch {
                                    var last = 0f
                                    AnimationState(0f, speed).animateDecay(exponentialDecay()) {
                                        val delta = value - last
                                        last = value
                                        scrollByPixels(-ux * delta, -uy * delta)
                                    }
                                }
                            }
                        }
                        !moving && chartDown != null -> {
                            // A tap on a chart selects it; on the selected chart, it opens the chart's menu.
                            focus.requestFocus()
                            pendingMenu?.cancel()
                            if (model.selectedChart == chartDown.id) model.menuOpen = true else model.selectChart(chartDown.id)
                        }
                        !moving -> {
                            if (model.selectedChart != null) model.selectChart(null)
                            val cell = hit(down.position) ?: return@awaitEachGesture
                            focus.requestFocus()
                            // A tap elsewhere ends fill mode.
                            if (model.filling) model.endFill()
                            if (model.moving) model.endMoving()
                            val now2 = down.uptimeMillis
                            val (time, r, c) = lastTap
                            val target = model.cells.mergeAt(cell.first, cell.second)?.let { it.row to it.col } ?: cell
                            pendingMenu?.cancel()
                            if (now2 - time < viewConfiguration.doubleTapTimeoutMillis && r == target.first && c == target.second) {
                                lastTap = Triple(0L, -1, -1)
                                model.menuOpen = false
                                model.select(cell.first, cell.second)
                                model.beginEdit()
                            } else {
                                lastTap = Triple(now2, target.first, target.second)
                                if (model.selection.contains(cell.first, cell.second)) {
                                    // A tap on the selection opens the menu, once it's clear it isn't a double tap.
                                    val wait = viewConfiguration.doubleTapTimeoutMillis
                                    pendingMenu = scope.launch {
                                        delay(wait)
                                        if (!model.editing) model.menuOpen = true
                                    }
                                } else {
                                    model.select(cell.first, cell.second)
                                }
                            }
                        }
                    }
                }
            },
    ) {
        Canvas(Modifier.fillMaxSize()) {
            // Read the state the frame depends on, so it redraws when any of it changes.
            val layout = model.layout
            val cells = model.cells
            val selection = model.selection
            val active = cells.mergeAt(model.row, model.col) ?: SheetRange(model.row, model.col, 1, 1)
            if (size.width == 0) return@Canvas
            val frame = SheetPainter.Frame(
                geometry = geometry(),
                cells = cells,
                fontFamily = layout?.fontFamily ?: "Calibri",
                fontSize = layout?.fontSize ?: 11.0,
                showGridlines = layout?.showGridlines ?: true,
                rtl = layout?.rightToLeft == true,
                selection = selection.range,
                chrome = chrome,
                headerTextSize = headerTextSize,
                active = active,
                handles = !model.editing && (selection.kind == SheetSelection.Kind.CELLS),
                pointerHandle = mouse && model.editable,
                hover = hover?.takeIf { mouse }?.let { (r, c) -> cells.mergeAt(r, c) ?: SheetRange(r, c, 1, 1) },
                guide = guide,
                filling = model.filling,
                fillPreview = model.fillPreview,
                trace = model.traceArrows,
                copied = model.copied,
                antsPhase = antsPhase?.value ?: 0f,
                charts = model.charts.map { c ->
                    val selected = c.id != null && c.id == model.selectedChart
                    val drag = chartDrag?.takeIf { selected }
                    val shown = if (drag != null) c.copy(anchor = c.anchor.copy(dx = c.anchor.dx + drag.x / (density * scroll.zoom), dy = c.anchor.dy + drag.y / (density * scroll.zoom))) else c
                    SheetPainter.ChartDraw(
                        shown, c.id?.let { pictures[it] }, selected,
                        title = if (c.unsupported) unsupportedNames[c.id to c.unsupportedType] ?: c.title else null,
                        message = if (c.unsupported) unsupportedNote else null,
                    )
                },
            )
            drawIntoCanvas { painter.draw(it.nativeCanvas, frame) }
        }
        // The context menu hangs from the selection's bottom-left corner (kept on screen). Placed in the layout phase
        // (R5): reading the scroll here, in composition, recomposed the whole grid on every frame of a scroll.
        if (size.width > 0) {
            Box(
                Modifier.offset {
                    val g = geometry()
                    val (start, end) = handlePoints(g, model.selection.range)
                    val x = start[0].coerceIn(g.headerWidth, maxOf(g.headerWidth, size.width - 1f))
                    val y = end[1].coerceIn(g.headerHeight, maxOf(g.headerHeight, size.height - 1f))
                    val screenX = if (model.layout?.rightToLeft == true) size.width - x else x
                    IntOffset(screenX.toInt(), y.toInt())
                }.size(1.dp),
            ) { contextMenu() }
        }
        if (accessibility && size.width > 0) {
            // R5 (the R3 carry-over): each node's bounds are its drawn cell. Compose grows a clickable node smaller than
            // the 48 dp minimum touch target in its accessibility bounds and its hover hit test, so a 15 pt row was
            // reported about a row higher than drawn and touch exploration landed on the next row down; the cells
            // take no minimum, and every row is exactly where it is drawn.
            val base = LocalViewConfiguration.current
            CompositionLocalProvider(LocalViewConfiguration provides remember(base) { ExactTouchBounds(base) }) {
                AccessibleCells(model, geometry())
            }
        }
    }
}

/**
 * The grid's hardware keys (R3 Part 2): a key in [OfficeShortcuts.SHEETS] runs its command ([SheetKeys.perform]);
 * any other printable key starts an edit with it ([SheetKeys.typed]: not under Ctrl alone; AltGr's Alt or Ctrl+Alt do). The grid holds no text, so no composition can be in
 * progress here; the formula bar keeps Docs' IME rule.
 */
private fun handleKey(model: SheetsModel, event: androidx.compose.ui.input.key.KeyEvent): Boolean {
    val native = event.nativeKeyEvent
    if (event.isMetaPressed) return false
    val key = OfficeKeys.namedKey(native)
    val command = key?.let { OfficeShortcuts.matchSheet(it, OfficeKeys.modifiers(native), "android") }
    if (command != null) return SheetKeys.perform(model, command, rtl = model.layout?.rightToLeft == true, arrow = key in ARROWS, repeat = native.repeatCount > 0)
    // Any other printable key types, AltGr's characters included (review I2).
    val typed = SheetKeys.typed(event.utf16CodePoint, event.isCtrlPressed, event.isAltPressed, event.isMetaPressed) ?: return false
    if (!model.editable) return false
    model.beginEdit(typed)
    return true
}

private val ARROWS = setOf("up", "down", "left", "right")

/**
 * How far a sheet scrolls, in points: past the used range and the selection by [EXTRA_ROWS] and [EXTRA_COLS], and far
 * enough that every chart's rectangle can be brought fully on screen (R5e: a chart anchored past the used range could
 * not be scrolled to).
 */
internal fun scrollLimits(
    g: SheetGeometry, rows: SheetAxis, cols: SheetAxis, used: SheetRange?, selection: SheetSelection, row: Int, col: Int,
    charts: List<SheetChart>,
): Pair<Double, Double> {
    val lastRow = maxOf((used?.let { it.row + it.rows } ?: 0), minOf(selection.lastRow, row) + 1) + EXTRA_ROWS
    val lastCol = maxOf((used?.let { it.col + it.cols } ?: 0), minOf(selection.lastCol, col) + 1) + EXTRA_COLS
    var rowsEnd = rows.offset(minOf(lastRow, SheetAxis.MAX_ROWS)) - rows.offset(g.frozenRows)
    var colsEnd = cols.offset(minOf(lastCol, SheetAxis.MAX_COLS)) - cols.offset(g.frozenCols)
    for (c in charts) {
        val a = c.anchor
        colsEnd = maxOf(colsEnd, cols.offset(a.col) + a.dx + a.width - cols.offset(g.frozenCols) + CHART_SCROLL_MARGIN)
        rowsEnd = maxOf(rowsEnd, rows.offset(a.row) + a.dy + a.height - rows.offset(g.frozenRows) + CHART_SCROLL_MARGIN)
    }
    val paneW = maxOf(0.0, (g.width - g.paneX) / g.scale)
    val paneH = maxOf(0.0, (g.height - g.paneY) / g.scale)
    return maxOf(0.0, colsEnd - paneW) to maxOf(0.0, rowsEnd - paneH)
}

/** Room (points) left past a chart's far edge when it is scrolled to. */
private const val CHART_SCROLL_MARGIN = 12.0

/** A key that is equal only to itself (a state's value compared by instance, not by content). */
private class Identity(private val value: Any) {
    override fun equals(other: Any?) = other is Identity && other.value === value
    override fun hashCode() = System.identityHashCode(value)
}

/** A chart GridCraft skipped, by its plot's `type` (`surface3D`, `regionMap`, …): never the raw type name (R5e M10). */
@Composable
internal fun unsupportedChartName(type: String?): String = stringResource(
    when {
        type == null -> R.string.sheets_chart_unsupported_unknown
        type.contains("surface", ignoreCase = true) -> R.string.sheets_chart_unsupported_surface
        type.contains("map", ignoreCase = true) -> R.string.sheets_chart_unsupported_map
        else -> R.string.sheets_chart_unsupported_unknown
    },
)

/** A chart kind's spoken type ("Column chart" reads "Column, chart"). */
@Composable
internal fun chartTypeName(kind: String): String = stringResource(
    when (com.usesenko.app.office.sheets.charts.SheetChart.family(kind)) {
        "column" -> R.string.sheets_chart_type_column
        "bar" -> R.string.sheets_chart_type_bar
        "line" -> R.string.sheets_chart_type_line
        "area" -> R.string.sheets_chart_type_area
        "pie" -> R.string.sheets_chart_type_pie
        "doughnut" -> R.string.sheets_chart_type_doughnut
        "scatter" -> R.string.sheets_chart_type_scatter
        "bubble" -> R.string.sheets_chart_type_bubble
        "radar" -> R.string.sheets_chart_type_radar
        "histogram" -> R.string.sheets_chart_type_histogram
        "waterfall" -> R.string.sheets_chart_type_waterfall
        "funnel" -> R.string.sheets_chart_type_funnel
        "treemap" -> R.string.sheets_chart_type_treemap
        "sunburst" -> R.string.sheets_chart_type_sunburst
        "boxWhisker" -> R.string.sheets_chart_type_box
        "stock" -> R.string.sheets_chart_type_stock
        "combo" -> R.string.sheets_chart_type_combo
        else -> R.string.sheets_chart_type_other
    },
)

/** The platform's [ViewConfiguration] without a minimum touch target: a node's touch and accessibility bounds are its own. */
private class ExactTouchBounds(private val base: ViewConfiguration) : ViewConfiguration by base {
    override val minimumTouchTargetSize: DpSize get() = DpSize.Zero
}

/** Whether an accessibility service is on (TalkBack, Switch Access, a test's UiAutomation). */
@Composable
private fun rememberAccessibilityEnabled(): Boolean {
    val context = LocalContext.current
    val manager = remember(context) { context.getSystemService(Context.ACCESSIBILITY_SERVICE) as AccessibilityManager }
    var enabled by remember { mutableStateOf(manager.isEnabled) }
    DisposableEffect(manager) {
        val listener = AccessibilityManager.AccessibilityStateChangeListener { enabled = it }
        manager.addAccessibilityStateChangeListener(listener)
        onDispose { manager.removeAccessibilityStateChangeListener(listener) }
    }
    return enabled
}

/** One accessibility node per visible cell and header, over the drawn grid. */
@Composable
private fun AccessibleCells(model: SheetsModel, g: SheetGeometry) {
    val density = LocalDensity.current.density
    val formula = stringResource(R.string.sheets_cell_formula)
    val blank = stringResource(R.string.sheets_cell_blank)
    val columnLabel = stringResource(R.string.sheets_column_header)
    val rowLabel = stringResource(R.string.sheets_row_header)
    val rtl = model.layout?.rightToLeft == true
    fun x(left: Float, right: Float) = if (rtl) g.width - right else left
    val context = LocalContext.current
    // The context menu's items as each cell's TalkBack actions (Insert and Delete as their entire-row and
    // entire-column forms); an action on a cell outside the selection selects the cell first.
    val actionItems = model.menuItems.flatMap { item ->
        if (item.action == SheetAction.INSERT_CHOICE || item.action == SheetAction.DELETE_CHOICE) {
            SheetMenu.choices(item.action, model.commands, model.editable)
        } else {
            listOf(item)
        }
    }.filter { it.enabled && it.action != SheetAction.FILL }
    val editLabel = stringResource(R.string.sheets_cell_edit)
    val labels = actionItems.associate { it.action to context.getString(it.action.label) }
    val rows = (0 until g.frozenRows) + g.visibleRows.take(MAX_ACCESSIBLE_LINES)
    val cols = (0 until g.frozenCols) + g.visibleCols.take(MAX_ACCESSIBLE_LINES)
    // Every node is exactly what shows of its cell or header: clipped to its pane (frozen panes, headers, the grid's
    // edges), and left out when nothing of it shows (R5c review I2).
    @Composable
    fun node(r: FloatArray, modifier: Modifier) {
        val left = x(r[0], r[2])
        Box(
            Modifier.offset { IntOffset(left.toInt(), r[1].toInt()) }
                .size(((r[2] - r[0]) / density).dp, ((r[3] - r[1]) / density).dp)
                .then(modifier),
        )
    }
    for (col in cols) {
        val r = g.visibleColumnHeader(col) ?: continue
        node(r, Modifier.semantics { contentDescription = String.format(columnLabel, columnName(col)); heading() })
    }
    for (row in rows) {
        val r = g.visibleRowHeader(row) ?: continue
        node(r, Modifier.semantics { contentDescription = String.format(rowLabel, row + 1); heading() })
    }
    // A merge whose top-left cell is outside the lines shown (a frozen title merged across many columns, scrolled right)
    // still gets its one node, at that cell, over what shows of it.
    val shown = HashSet<Long>()
    for (row in rows) {
        for (col in cols) {
            val merge = model.cells.mergeAt(row, col)
            val r = merge ?: SheetRange(row, col, 1, 1)
            if (!shown.add(SheetCells.key(r.row, r.col))) continue
            val rect = g.visible(r) ?: continue
            val cell = model.cells.at(r.row, r.col)?.cell
            val name = cellName(r.row, r.col)
            val description = buildString {
                append(name)
                append(", ")
                append(if (cell == null || cell.text.isEmpty()) blank else cell.text)
                if (cell?.formula == true) append(", ").append(formula)
            }
            val isSelected = model.selection.contains(r.row, r.col)
            val anchorRow = r.row
            val anchorCol = r.col
            node(
                rect,
                Modifier.testTag("sheets.cell.$name").semantics {
                    contentDescription = description
                    selected = isSelected
                    collectionItemInfo = CollectionItemInfo(anchorRow, r.rows, anchorCol, r.cols)
                    // As a tap: selects, and on the selection opens the menu.
                    onClick {
                        if (model.selection.contains(anchorRow, anchorCol)) model.menuOpen = true else model.select(anchorRow, anchorCol)
                        true
                    }
                    val select = { if (!model.selection.contains(anchorRow, anchorCol)) model.select(anchorRow, anchorCol) }
                    customActions = buildList {
                        if (model.editable) add(CustomAccessibilityAction(editLabel) { select(); model.beginEdit(); true })
                        for (item in actionItems) {
                            add(CustomAccessibilityAction(labels.getValue(item.action)) { select(); model.perform(item.action); true })
                        }
                    }
                },
            )
        }
    }
    // Composed after the cells, so a chart over cells is what touch exploration finds there.
    // R5 wave 2: each chart that shows is one node, over what shows of it: its title, its type and "chart"; a tap selects
    // it, and its actions are the chart's menu (Show data selects its source).
    val chartWord = stringResource(R.string.sheets_chart)
    val separator = stringResource(R.string.sheets_list_separator)
    val untitled = stringResource(R.string.sheets_chart_untitled)
    val showDataLabel = stringResource(R.string.sheets_chart_show_data)
    val deleteLabel = stringResource(R.string.sheets_chart_delete)
    val panes = g.panes()
    for (c in model.charts) {
        // The part of the chart that shows in the pane it shows most in: a chart in frozen rows is reached there, not
        // at the scrolling pane's mapping of the same cells (R5e M1).
        var clipped: FloatArray? = null
        var best = 0f
        for (pane in panes) {
            val r = chartRect(pane.geometry, c)
            val box = floatArrayOf(maxOf(r[0], pane.left), maxOf(r[1], pane.top), minOf(r[2], pane.right), minOf(r[3], pane.bottom))
            val area = (box[2] - box[0]) * (box[3] - box[1])
            if (box[2] > box[0] && box[3] > box[1] && area > best) {
                best = area
                clipped = box
            }
        }
        val box = clipped ?: continue
        val title = c.title ?: if (c.unsupported) unsupportedChartName(c.unsupportedType) else untitled
        val type = if (c.unsupported) "" else chartTypeName(c.kind)
        val description = listOf(title, type, chartWord).filter { it.isNotEmpty() }.joinToString(separator)
        val selectedChart = c.id != null && c.id == model.selectedChart
        val id = c.id
        node(
            box,
            Modifier.testTag("sheets.chart.${c.id ?: "skipped"}").semantics {
                contentDescription = description
                selected = selectedChart
                onClick {
                    if (id != null) model.selectChart(id)
                    true
                }
                if (id != null) {
                    // Show data changes nothing, so it stays for a read-only file; Delete needs an editable one. Show data
                    // is offered only for a chart whose source cells the screen knows (R5 ruling).
                    customActions = buildList {
                        if (model.canShowChartData(id)) add(CustomAccessibilityAction(showDataLabel) { model.selectChart(id); model.showChartData() })
                        if (model.editable) add(CustomAccessibilityAction(deleteLabel) { model.selectChart(id); model.deleteChart(); true })
                    }
                }
            },
        )
    }
}

private const val SELECTION = 0xFFAF451F.toInt()

/** Ember at 12%: the tint over a selected range. */
private const val SELECTION_TINT = 0x1FAF451F

/** One march of the copy marker's ants. */
private const val ANTS_MS = 600
private const val EXTRA_ROWS = 200
private const val EXTRA_COLS = 26

/** How near a header border (dp) the pointer resizes, and its square fill handle's reach. */
private const val BORDER_SLOP_DP = 4f
private const val POINTER_HANDLE_DP = 6f

/** Room left between the selection and a bottom sheet's top edge (dp). */
private const val SHEET_CLEARANCE_DP = 8f

/** One wheel notch scrolls this far (dp). */
private const val WHEEL_STEP_DP = 48f

/** At most this many rows and columns of nodes (a 25% zoom-out would otherwise make thousands). */
private const val MAX_ACCESSIBLE_LINES = 60
