package com.usesenko.app.decks.office

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size

/**
 * The canvas's floating control (spec 5.1): Select, Draw (menu), Zoom (menu). The tools map onto `DeckModel.touchTool`, whose
 * gesture ops are unchanged; Shape, Text and Pan are no longer tools (ruling 10). Pure; pinned by
 * src/shared/decks/ui/canvas-cases.json. iOS twin: SlideCanvas.swift.
 */
object SlideCanvas {
    enum class Tool(val value: String, val touchTool: String) {
        SELECT("select", "Select"), PEN("pen", "Pen"), HIGHLIGHTER("highlighter", "Highlighter"), ERASER("eraser", "Eraser"),
        SCRIBBLE("scribble", "Scribble"), FREEFORM("freeform", "Freeform"), CURVE("curve", "Curve");

        val isDraw: Boolean get() = this != SELECT
        val tag: String get() = if (this == SELECT) "slides.canvas.tool.select" else "slides.canvas.tool.draw.$value"
    }

    /** A guide the deck keeps (`document.guides`): a line down ([vertical]) or across the slide at [pos] slide points. */
    data class Guide(val vertical: Boolean, val pos: Double)

    /** The deck's guides, drawn dashed over the slide while View › Guides is on; an entry without a finite position is left out. */
    fun guides(document: org.json.JSONObject?): List<Guide> {
        val list = document?.optJSONArray("guides") ?: return emptyList()
        return (0 until list.length()).mapNotNull { i ->
            val guide = list.optJSONObject(i) ?: return@mapNotNull null
            val pos = (guide.opt("pos") as? Number)?.toDouble()?.takeIf { it.isFinite() } ?: return@mapNotNull null
            Guide(guide.opt("vertical") == true, pos)
        }
    }

    /** The Draw menu's items, in order. */
    val DRAW_TOOLS = listOf(Tool.PEN, Tool.HIGHLIGHTER, Tool.ERASER, Tool.SCRIBBLE, Tool.FREEFORM, Tool.CURVE)

    /** The control's tool for `DeckModel.touchTool`; anything else (the old Shape, Text and Pan chips) reads as Select. */
    fun tool(touchTool: String): Tool = Tool.entries.firstOrNull { it.touchTool == touchTool } ?: Tool.SELECT

    /** The tool Draw's face shows: the current draw tool, else the last one used, else Pen. */
    fun drawFace(current: Tool, last: Tool?): Tool = when {
        current.isDraw -> current
        last != null && last.isDraw -> last
        else -> Tool.PEN
    }

    /** The tool state after a choice on the control: `DeckModel.touchTool` and `multiselect`. */
    data class Choice(val touchTool: String, val multiselect: Boolean)

    /** Select's tap or a Draw ▾ item: it ends Select Multiple, so neither Select's face nor the toggle stays lit beside it. */
    fun choose(tool: Tool): Choice = Choice(tool.touchTool, false)

    /** The Select Multiple toggle: turning it on also chooses Select, the only tool it means something for. */
    fun selectMultiple(on: Boolean, touchTool: String): Choice = Choice(if (on) Tool.SELECT.touchTool else touchTool, on)

    /** The tools whose paths are drawn point by point and finished from the path row (the engine's `drawingFreeform`). */
    fun reservesPathRow(tool: Tool): Boolean = tool == Tool.FREEFORM || tool == Tool.CURVE

    /** The control's inset from the canvas's top-end corner, and the fitted slide's margin, in dp. */
    const val TOOLS_INSET = 12f
    const val SLIDE_MARGIN = 16f

    /** The fitted slide's width (zoom 1): the area less its margin on every side, at the slide's aspect. */
    fun fitWidth(area: Size, aspect: Float): Float =
        minOf(maxOf(1f, area.width - 2 * SLIDE_MARGIN), maxOf(1f, area.height - 2 * SLIDE_MARGIN) * aspect)

    /** Where the overlay (the control, and the path row under it while it shows or is reserved) sits in the canvas area. */
    fun toolsFrame(area: Size, tools: Size): Rect =
        Rect(Offset(area.width - TOOLS_INSET - tools.width, TOOLS_INSET), tools)

    /**
     * The band at the top of the canvas the fitted slide leaves to the floating control: none when the slide, centred in the
     * whole area, already misses it (a wide window's side margin), else the overlay's height, so the slide fits below it with
     * its usual margin (a phone in landscape, a narrow window, a large font scale). At zoom 1 the slide never sits under the
     * control; zooming in or panning may move it there, as in PowerPoint. iOS twin: DeckCanvas.toolsBand.
     */
    fun toolsBand(area: Size, aspect: Float, tools: Size): Float {
        val width = fitWidth(area, aspect)
        val height = width / aspect
        val slide = Rect(Offset((area.width - width) / 2, (area.height - height) / 2), Size(width, height))
        return if (slide.overlaps(toolsFrame(area, tools))) tools.height else 0f
    }

    /** The slide's frame in the canvas area at zoom 1, unpanned: what DeckCanvas lays out (centred below the band). */
    fun slideFrame(area: Size, aspect: Float, tools: Size): Rect {
        val band = toolsBand(area, aspect, tools)
        val width = fitWidth(Size(area.width, area.height - band), aspect)
        val height = width / aspect
        return Rect(Offset(area.width / 2 - width / 2, band + (area.height - band) / 2 - height / 2), Size(width, height))
    }

    enum class Zoom(val value: String) {
        FIT("fit"), IN("in"), OUT("out");

        val tag: String get() = "slides.canvas.tool.zoom.$value"
    }

    const val MIN_ZOOM = 0.1
    const val MAX_ZOOM = 4.0
    const val STEP = 1.25

    fun zoom(step: Zoom, from: Double): Double = when (step) {
        Zoom.FIT -> 1.0
        Zoom.IN -> minOf(MAX_ZOOM, from * STEP)
        Zoom.OUT -> maxOf(MIN_ZOOM, from / STEP)
    }

    /** Zoom In stops at 400 percent, Zoom Out at 10 percent; Fit always works (it also re-centres a panned slide). */
    fun canZoom(step: Zoom, from: Double): Boolean = when (step) {
        Zoom.FIT -> true
        Zoom.IN -> from < MAX_ZOOM - 1e-9
        Zoom.OUT -> from > MIN_ZOOM + 1e-9
    }

    /** A pinch's zoom from the zoom it started at, clamped. It scales about the slide's centre; DeckCanvas adds [focalShift]. */
    fun pinch(start: Double, scale: Double): Double = (start * scale).coerceIn(MIN_ZOOM, MAX_ZOOM)

    /** How far a pinch moves the slide so the point under the fingers stays put (S4 carry; ruling 16); `to` is the clamped zoom. iOS twin: SlideCanvas.focalShift. */
    fun focalShift(dx: Double, dy: Double, from: Double, to: Double): Pair<Double, Double> =
        if (from <= 0) 0.0 to 0.0 else (1 - to / from).let { k -> dx * k to dy * k }

    /** The smallest drawn size, in dp, of a selection whose handles show (S4 critique #5). */
    const val HANDLES_MIN_DP = 16f

    /**
     * Whether a selected object's handles are drawn: not for a near-zero object (a picture still on its way in), whose 8
     * handles would clump into a blob. [width] and [height] are the handles' extent on screen in dp; a line (one side 0)
     * still shows them. iOS twin: SlideCanvas.drawsHandles.
     */
    fun drawsHandles(width: Float, height: Float): Boolean = maxOf(width, height) >= HANDLES_MIN_DP

    /** The fingers' point from the slide box's centre, which graphicsLayer scales about. */
    fun focalOffset(x: Double, y: Double, width: Double, height: Double): Pair<Double, Double> = (x - width / 2) to (y - height / 2)

    /** What drew a stroke, for palm rejection: the stylus (its eraser end too) or anything else (a finger, a palm, a mouse). */
    enum class Pointer { FINGER, STYLUS }

    fun pointer(type: androidx.compose.ui.input.pointer.PointerType): Pointer = when (type) {
        androidx.compose.ui.input.pointer.PointerType.Stylus, androidx.compose.ui.input.pointer.PointerType.Eraser -> Pointer.STYLUS
        else -> Pointer.FINGER
    }

    /** What a pointer that lands on the slide does to the stroke. */
    enum class Start {
        /** It starts a stroke. */
        TRACK,
        /** It is ignored: a finger or palm resting while the stylus draws. */
        IGNORE,
        /** It ends the stroke in progress without a gesture (or starts none): a second touch of its type, two fingers. */
        CANCEL,
        /** It ends a finger's or palm's stroke without a gesture and starts its own: the stylus landing on it. */
        REPLACE,
    }

    /**
     * The stroke rule (palm rejection). [tracking]: the pointer type of the stroke in progress, if any; [sameTypeDown]: how
     * many pointers of the new pointer's type are down, the new one included. iOS twin: SlidesCanvasInputView.start.
     */
    fun start(tracking: Pointer?, new: Pointer, sameTypeDown: Int): Start {
        if (tracking != null) {
            if (tracking == Pointer.STYLUS) return if (new == Pointer.STYLUS) Start.CANCEL else Start.IGNORE
            return if (new == Pointer.STYLUS && sameTypeDown == 1) Start.REPLACE else Start.CANCEL
        }
        return if (sameTypeDown > 1) Start.CANCEL else Start.TRACK
    }

    /**
     * The pointers that pan and pinch (two or more make one), from those [down] (id and type): none while the stylus
     * draws, and never one in [palms], the pointers that landed while it drew, which stay ignored until they lift.
     */
    fun panFingers(down: List<Pair<Long, Pointer>>, palms: Set<Long>, stylusDrawing: Boolean): List<Long> =
        if (stylusDrawing) emptyList() else down.filter { (id, type) -> type == Pointer.FINGER && id !in palms }.map { it.first }
}
