package com.usesenko.app.office.docs.editor

import com.usesenko.app.office.core.OfficeCommand
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

// The WordCraft canvas's non-visual parts (D2b prototype; iOS: DocsCanvasModel.swift): positions, the page view's
// geometry, which raster tiles an edit makes stale, the IME composition, the ribbon's commands and selection rects.
// Tested by DocsCanvasModelTest on the JVM.

/** The story a position is in (WordCraft's `StoryRef`: `"body"` or `{"part": n}`). */
sealed class DocsStory : Comparable<DocsStory> {
    data object Body : DocsStory()
    data class Part(val index: Int) : DocsStory()

    override fun compareTo(other: DocsStory): Int = when {
        this is Body && other is Body -> 0
        this is Body -> -1
        other is Body -> 1
        else -> (this as Part).index.compareTo((other as Part).index)
    }
}

/**
 * A WordCraft position `{"story","path","off"}`: `off` is a UTF-8 byte offset in the paragraph at `path` (`[block]`,
 * or `[block, row, cell, block]` in a cell). Paths compare lexicographically, which is document order.
 */
data class DocsPos(val path: List<Int>, val off: Int, val story: DocsStory = DocsStory.Body) : Comparable<DocsPos> {
    fun json(): JSONObject = JSONObject()
        .put("story", when (story) { DocsStory.Body -> "body"; is DocsStory.Part -> JSONObject().put("part", story.index) })
        .put("path", JSONArray(path))
        .put("off", off)

    override fun compareTo(other: DocsPos): Int {
        story.compareTo(other.story).let { if (it != 0) return it }
        for (i in 0 until min(path.size, other.path.size)) path[i].compareTo(other.path[i]).let { if (it != 0) return it }
        if (path.size != other.path.size) return path.size.compareTo(other.path.size)
        return off.compareTo(other.off)
    }

    companion object {
        fun from(json: JSONObject?): DocsPos? {
            if (json == null) return null
            val path = json.optJSONArray("path") ?: return null
            if (!json.has("off")) return null
            val story = when (val s = json.opt("story")) {
                null, "body" -> DocsStory.Body
                is JSONObject -> DocsStory.Part(s.optInt("part", -1).takeIf { it >= 0 } ?: return null)
                else -> return null
            }
            return DocsPos((0 until path.length()).map { path.getInt(it) }, json.getInt("off"), story)
        }
    }
}

/** A rect in page points. */
data class DocsRect(val x: Float, val y: Float, val w: Float, val h: Float) {
    val bottom: Float get() = y + h
    val right: Float get() = x + w
}

/** WordCraft's caret for a position (`WD_HIT`), in page points. */
data class DocsCaret(val page: Int, val x: Float, val top: Float, val height: Float) {
    companion object {
        fun from(json: JSONObject?): DocsCaret? {
            if (json == null || !json.has("page")) return null
            return DocsCaret(json.getInt("page"), json.getDouble("x").toFloat(), json.getDouble("top").toFloat(), json.getDouble("height").toFloat())
        }
    }
}

/**
 * One raster tile: a strip of a page [DocsTileGrid.tileHeight] points tall, the page's full width or, zoomed in, one of
 * its [DocsTileGrid.columns] ([col]: 0 unless the page is drawn wider than one tile may be).
 */
data class DocsTileKey(val page: Int, val row: Int, val col: Int = 0)

/**
 * How pages are cut into raster tiles at a pixel scale (pixels per page point): strips [tileHeight] points tall, split
 * into columns when a strip would be wider than [MAX_WIDTH_PIXELS], so no tile is more than [MAX_WIDTH_PIXELS] x
 * [MAX_HEIGHT_PIXELS] (well under WordCraft's 4 Mpx raster limit) at any zoom. At the fit on a phone it is one
 * full-width strip per 256 points, as before pinch to zoom. iOS: DocsTileGrid.
 */
class DocsTileGrid(val pixelScale: Float) {
    /** A strip's height in page points. */
    val tileHeight: Float = max(16f, min(DocsPageGeometry.TILE_HEIGHT, kotlin.math.floor(MAX_HEIGHT_PIXELS / max(pixelScale, 0.01f))))

    /** How many columns a page [pageWidth] points wide is cut into. */
    fun columns(pageWidth: Float): Int = max(1, ceil(pageWidth * pixelScale / MAX_WIDTH_PIXELS).toInt())

    override fun equals(other: Any?): Boolean = other is DocsTileGrid && other.pixelScale == pixelScale
    override fun hashCode(): Int = pixelScale.hashCode()

    companion object {
        const val MAX_WIDTH_PIXELS = 1280f
        const val MAX_HEIGHT_PIXELS = 1024f
        /** One pixel per point: 256-point full-width strips. */
        val STANDARD = DocsTileGrid(1f)
    }
}

/** A point on a page, in its points. */
data class DocsPagePoint(val page: Int, val x: Float, val y: Float)

/**
 * Docs' page view: pages one under another with gaps, as wide as the view allows (less a side margin), up to
 * [MAX_ZOOM] on a wide window, centred. View units are whatever `width` is in (pixels on Android).
 */
class DocsPageGeometry(val pages: List<Pair<Float, Float>>, val width: Float, val unit: Float = 1f, userScale: Float = 1f) {
    val zoom: Float
    /** The content's width: the view's, or wider when the user scale makes a page wider. */
    val contentWidth: Float
    private val tops: List<Float>

    init {
        val widest = pages.maxOfOrNull { it.first } ?: 612f
        zoom = max(0.1f * unit, min(MAX_ZOOM * unit, (width - 2 * MARGIN * unit) / widest)) * clampedScale(userScale)
        contentWidth = max(width, widest * zoom + 2 * MARGIN * unit)
        var y = GAP * unit
        tops = pages.map { page -> y.also { y += page.second * zoom + GAP * unit } }
    }

    val contentHeight: Float get() = if (pages.isEmpty()) 0f else frame(pages.size - 1).bottom + GAP * unit

    fun frame(page: Int): DocsRect {
        val w = pages[page].first * zoom
        return DocsRect(max(MARGIN * unit, (width - w) / 2), tops[page], w, pages[page].second * zoom)
    }

    fun viewRect(rect: DocsRect, page: Int): DocsRect {
        val f = frame(page)
        return DocsRect(f.x + rect.x * zoom, f.y + rect.y * zoom, rect.w * zoom, rect.h * zoom)
    }

    /** The page under a view point (the nearest in a gap), and the point in its points, clamped to it. */
    fun pagePoint(x: Float, y: Float): DocsPagePoint? {
        val at = location(x, y) ?: return null
        return DocsPagePoint(at.page, at.x.coerceIn(0f, pages[at.page].first), at.y.coerceIn(0f, pages[at.page].second))
    }

    /**
     * The page under a view point (the nearest in a gap), and the point in its points, not clamped: off the page it is
     * outside the page's size (pinch to zoom keeps it under the fingers wherever they are).
     */
    fun location(x: Float, y: Float): DocsPagePoint? {
        if (pages.isEmpty()) return null
        var page = 0
        for (i in pages.indices) if (y >= tops[i] - GAP * unit / 2) page = i
        val f = frame(page)
        return DocsPagePoint(page, (x - f.x) / zoom, (y - f.y) / zoom)
    }

    /** A page point in the view. */
    fun viewPoint(x: Float, y: Float, page: Int): Pair<Float, Float> {
        val f = frame(page)
        return (f.x + x * zoom) to (f.y + y * zoom)
    }

    fun rows(page: Int, grid: DocsTileGrid = DocsTileGrid.STANDARD): Int = ceil(pages[page].second / grid.tileHeight).toInt()

    fun tileArea(key: DocsTileKey, grid: DocsTileGrid = DocsTileGrid.STANDARD): DocsRect {
        val (w, h) = pages[key.page]
        val top = key.row * grid.tileHeight
        val width = w / grid.columns(w)
        return DocsRect(key.col * width, top, width, min(grid.tileHeight, h - top))
    }

    /** The tiles a band of the view (top to bottom, and left to right when given) shows, in order. */
    fun tiles(
        top: Float,
        bottom: Float,
        grid: DocsTileGrid = DocsTileGrid.STANDARD,
        left: Float = Float.NEGATIVE_INFINITY,
        right: Float = Float.POSITIVE_INFINITY,
    ): List<DocsTileKey> = pages.indices.flatMap { page ->
        val f = frame(page)
        if (f.bottom < top || f.y > bottom || f.right < left || f.x > right) emptyList()
        else (0 until rows(page, grid)).flatMap { row -> (0 until grid.columns(pages[page].first)).map { DocsTileKey(page, row, it) } }
            .filter { val r = viewRect(tileArea(it, grid), page); r.bottom >= top && r.y <= bottom && r.right >= left && r.x <= right }
    }

    companion object {
        const val GAP = 16f
        const val MARGIN = 12f
        const val MAX_ZOOM = 1.4f
        const val TILE_HEIGHT = 256f
        /** Make Larger and Make Smaller, and pinch to zoom ([DocsZoom]): the user's scale over the fit. */
        const val MIN_USER_SCALE = 0.5f
        const val MAX_USER_SCALE = 3f
        fun clampedScale(scale: Float): Float = scale.coerceIn(MIN_USER_SCALE, MAX_USER_SCALE)
    }
}

/**
 * Which cached tiles an edit makes stale. WordCraft gives no damage region, so the rule is conservative: from the
 * edited line's top to the end of the document, the page before too when the edit is near a page's top (lines can
 * flow back), and any page that no longer exists.
 */
object DocsTileInvalidation {
    const val FLOW_BACK = 144f

    /** [tileHeight]: the height ([DocsTileGrid.tileHeight]) of the grid the cached tiles were cut with. */
    fun dropped(
        cached: Set<DocsTileKey>,
        editPage: Int,
        editTop: Float,
        pageCount: Int,
        tileHeight: Float = DocsPageGeometry.TILE_HEIGHT,
    ): Set<DocsTileKey> = cached.filter { key ->
        when {
            key.page >= pageCount || key.page > editPage -> true
            key.page == editPage -> (key.row + 1) * tileHeight > editTop
            else -> key.page == editPage - 1 && editTop < FLOW_BACK
        }
    }.toSet()
}

/**
 * Pinch to zoom on the page view: its range over the fit, and the scroll that keeps the point under the fingers where
 * it is. iOS: DocsZoom in DocsCanvasModel.swift.
 */
object DocsZoom {
    /** The fit to the view's width (a two-finger double tap goes back to it). */
    const val FIT = 1f
    /** A pinch goes up to 3x the fit (Make Larger's limit too). */
    const val MAX_SCALE = DocsPageGeometry.MAX_USER_SCALE

    /** The user scale a pinch asks for, from the fit (or from where Make Smaller left it, when that is less) to 3x. */
    fun pinched(scale: Float, start: Float): Float = scale.coerceIn(min(FIT, start), MAX_SCALE)

    /**
     * The scroll (x, y) that shows [anchor] (a page and a point on it) at ([screenX], [screenY]) of [viewport], kept
     * within its scroll limits (the content, and the bars' insets).
     */
    fun scroll(anchor: DocsPagePoint, screenX: Float, screenY: Float, geometry: DocsPageGeometry, viewport: DocsViewport): Pair<Float, Float> {
        if (anchor.page >= geometry.pages.size) return viewport.minScrollX to viewport.minScrollY
        val (x, y) = geometry.viewPoint(anchor.x, anchor.y, anchor.page)
        return viewport.clamp(x - screenX, y - screenY, geometry)
    }

    /** [scroll] on a view [viewWidth] x [viewHeight] with no bars over it. */
    fun scroll(anchor: DocsPagePoint, screenX: Float, screenY: Float, geometry: DocsPageGeometry, viewWidth: Float, viewHeight: Float): Pair<Float, Float> =
        scroll(anchor, screenX, screenY, geometry, DocsViewport(viewWidth, viewHeight))
}

/**
 * The editor's bars over the canvas, edge to edge (in view units): the chrome above the page ([top]: the status bar,
 * the top bar, the title row, find…), below it ([bottom]: the keyboard bar or Ask Senko's collapsed sheet, the navigation bar and the
 * keyboard), and on a wide window the gray gutter beside the page column ([left], [right]; nothing covers those, the
 * pages fit between them at rest and pass over them zoomed in).
 */
data class DocsInsets(val top: Float = 0f, val bottom: Float = 0f, val left: Float = 0f, val right: Float = 0f)

/**
 * The canvas's view with the bars over it (iOS: the scroll view's content insets). Scroll offsets are content
 * coordinates at the view's top left, so at rest the scroll is (-[DocsInsets.left], -[DocsInsets.top]): the first page
 * starts below the top chrome, and the last can be scrolled up above the bottom chrome. iOS: DocsViewport.
 */
data class DocsViewport(val width: Float, val height: Float, val insets: DocsInsets = DocsInsets()) {
    /** The width the pages fit to: the view's less the side insets (the page column). */
    val fitWidth: Float get() = max(0f, width - insets.left - insets.right)

    // 0 - inset, not -inset: no negative zero (0f and -0f differ as boxed Floats).
    val minScrollX: Float get() = 0f - insets.left
    val minScrollY: Float get() = 0f - insets.top
    fun maxScrollX(geometry: DocsPageGeometry): Float = max(minScrollX, geometry.contentWidth - width + insets.right)
    fun maxScrollY(geometry: DocsPageGeometry): Float =
        max(minScrollY, if (geometry.pages.isEmpty()) minScrollY else geometry.contentHeight - height + insets.bottom)

    /** A scroll kept within the limits. */
    fun clamp(x: Float, y: Float, geometry: DocsPageGeometry): Pair<Float, Float> =
        x.coerceIn(minScrollX, maxScrollX(geometry)) to y.coerceIn(minScrollY, maxScrollY(geometry))

    /** The part of the view no bar covers, in the view's coordinates (the side insets are not covered). */
    val uncovered: DocsRect get() = DocsRect(0f, insets.top, width, max(0f, height - insets.top - insets.bottom))

    /** Whether [rect] (content coordinates) shows, at least in part, outside the bars at scroll ([scrollX], [scrollY]). */
    fun shows(rect: DocsRect, scrollX: Float, scrollY: Float): Boolean {
        val u = uncovered
        return rect.bottom > scrollY + u.y && rect.y < scrollY + u.bottom && rect.right >= scrollX && rect.x <= scrollX + width
    }

    /**
     * The scroll that shows [rect] (content coordinates; the caret) with [margin] around it between the bars, from
     * ([scrollX], [scrollY]): unchanged when it already shows; up or down and sideways only as far as needed.
     */
    fun reveal(rect: DocsRect, scrollX: Float, scrollY: Float, margin: Float, geometry: DocsPageGeometry): Pair<Float, Float> {
        val u = uncovered
        val y = when {
            rect.y - margin < scrollY + u.y -> rect.y - margin - u.y
            rect.bottom + margin > scrollY + u.bottom -> rect.bottom + margin - u.bottom
            else -> scrollY
        }
        val x = when {
            rect.x - margin < scrollX -> rect.x - margin
            rect.right + margin > scrollX + width -> rect.right + margin - width
            else -> scrollX
        }
        return clamp(x, y, geometry)
    }

    /**
     * The scroll after the bars change from [old] to these: the content keeps its place under the top chrome's edge (at
     * rest it stays at rest), then is kept within the limits.
     */
    fun follow(old: DocsViewport, scrollX: Float, scrollY: Float, geometry: DocsPageGeometry): Pair<Float, Float> {
        val x = if (scrollX <= old.minScrollX) minScrollX else scrollX
        return clamp(x, scrollY + old.insets.top - insets.top, geometry)
    }
}

/**
 * The raster tiles kept in memory: zoomed in, a long document's tiles add up, so past [MAX_PIXELS] the ones farthest
 * from what shows are dropped (drawn again when scrolled back to). iOS: DocsTileCache.
 */
object DocsTileCache {
    /** 16 Mpx: 64 MB of ARGB_8888 bitmaps, about ten phone pages at the fit. */
    const val MAX_PIXELS = 16L * 1024 * 1024

    class Entry(val key: DocsTileKey, val rect: DocsRect, val pixels: Long)

    /** The tiles to drop: none within the budget; else the farthest from [visible] first, never one that shows. */
    fun evicted(tiles: List<Entry>, visible: DocsRect, maxPixels: Long = MAX_PIXELS): Set<DocsTileKey> {
        var total = tiles.sumOf { it.pixels }
        if (total <= maxPixels) return emptySet()
        fun distance(r: DocsRect): Float {
            val dx = max(0f, max(visible.x - r.right, r.x - visible.right))
            val dy = max(0f, max(visible.y - r.bottom, r.y - visible.bottom))
            return kotlin.math.hypot(dx, dy)
        }
        fun shows(r: DocsRect) = r.x < visible.right && r.right > visible.x && r.y < visible.bottom && r.bottom > visible.y
        val dropped = mutableSetOf<DocsTileKey>()
        for (tile in tiles.filterNot { shows(it.rect) }.sortedByDescending { distance(it.rect) }) {
            if (total <= maxPixels) break
            dropped += tile.key
            total -= tile.pixels
        }
        return dropped
    }
}

/**
 * A two-finger double tap (back to the fit): two two-finger taps, each held at most [TAP_MAX_MS] without pinching, the
 * second down within [DOUBLE_TAP_MS] of the first's lift. Android has no detector for it (iOS: a UITapGestureRecognizer).
 */
class DocsTwoFingerTaps {
    private var lastUp: Long? = null

    /** One two-finger tap ended: true when it completes a double tap. */
    fun tap(downAt: Long, upAt: Long, moved: Boolean): Boolean {
        if (moved || upAt - downAt > TAP_MAX_MS) {
            lastUp = null
            return false
        }
        val previous = lastUp
        if (previous != null && downAt - previous <= DOUBLE_TAP_MS) {
            lastUp = null
            return true
        }
        lastUp = upAt
        return false
    }

    companion object {
        const val TAP_MAX_MS = 300L
        const val DOUBLE_TAP_MS = 300L
    }
}

/** The IME's composing text (Japanese, Chinese): kept on the host and drawn at the caret until committed (spec §7.3). */
class DocsComposition {
    var text: String? = null
        private set
    val isActive: Boolean get() = text != null

    /** setComposingText: empty text ends the composition with nothing to insert. */
    fun set(composing: String) {
        text = composing.ifEmpty { null }
    }

    /** finishComposingText: the text to insert, if any. */
    fun finish(): String? = text.also { text = null }

    /** commitText while composing replaces the composing text: the text to insert. */
    fun commit(committed: String): String {
        text = null
        return committed
    }

    /** Backspace: true when it edited the composing text (nothing reaches the document). */
    fun deleteBackward(): Boolean {
        val current = text ?: return false
        val cut = current.offsetByCodePoints(current.length, -1)
        set(current.substring(0, cut))
        return true
    }
}

/**
 * The editor's commands (buttons, the ribbon, the keyboard bar, shortcuts) on WordCraft. [edits]: it changes the
 * document's text or formatting (the canvas redraws from the paragraph it touched); undo, redo and selection
 * commands are handled apart. iOS: DocsWordCraftCommand.
 */
class DocsWordCraftCommand(val id: String, val params: JSONObject = JSONObject(), val edits: Boolean = true) {
    fun json(): JSONObject = JSONObject().put("id", id).put("params", params)

    /**
     * It can change the document: an edit, or undo and redo (Ask Senko's lock refuses these; ruling R3: an undo below the
     * message's history mark would make its squash inexact).
     */
    val changesDocument: Boolean get() = edits || id == "edit.undo" || id == "edit.redo"

    companion object {
        /**
         * null for Find (the editor's find bar). Next and Previous Cell are WordCraft's Tab and Shift+Tab in a table: the
         * next cell with its text selected (a new row after the last cell), the previous cell.
         */
        fun of(command: OfficeCommand): DocsWordCraftCommand? = when (command) {
            OfficeCommand.BOLD -> DocsWordCraftCommand("format.bold")
            OfficeCommand.ITALIC -> DocsWordCraftCommand("format.italic")
            OfficeCommand.UNDERLINE -> DocsWordCraftCommand("format.underline")
            OfficeCommand.STRIKETHROUGH -> DocsWordCraftCommand("format.strikethrough")
            OfficeCommand.SUBSCRIPT -> DocsWordCraftCommand("format.subscript")
            OfficeCommand.SUPERSCRIPT -> DocsWordCraftCommand("format.superscript")
            OfficeCommand.UNDO -> DocsWordCraftCommand("edit.undo", edits = false)
            OfficeCommand.REDO -> DocsWordCraftCommand("edit.redo", edits = false)
            OfficeCommand.SELECT_ALL -> DocsWordCraftCommand("select.all", edits = false)
            OfficeCommand.ALIGN_LEFT -> DocsWordCraftCommand("para.alignLeft")
            OfficeCommand.ALIGN_CENTER -> DocsWordCraftCommand("para.alignCenter")
            OfficeCommand.ALIGN_RIGHT -> DocsWordCraftCommand("para.alignRight")
            OfficeCommand.JUSTIFY -> DocsWordCraftCommand("para.justify")
            OfficeCommand.BULLETS -> DocsWordCraftCommand("para.bullets")
            OfficeCommand.NUMBERING -> DocsWordCraftCommand("para.numbering")
            OfficeCommand.INDENT -> DocsWordCraftCommand("para.indent")
            OfficeCommand.OUTDENT -> DocsWordCraftCommand("para.outdent")
            OfficeCommand.HEADING1 -> style("Heading 1")
            OfficeCommand.HEADING2 -> style("Heading 2")
            OfficeCommand.HEADING3 -> style("Heading 3")
            OfficeCommand.NORMAL -> style("Normal")
            OfficeCommand.NEXT_CELL -> DocsWordCraftCommand("text.tab")
            OfficeCommand.PREVIOUS_CELL -> DocsWordCraftCommand("text.backTab", edits = false)
            OfficeCommand.FIND -> null
        }

        /** A paragraph style by name or id (WordCraft's `para.style` takes either). */
        fun style(name: String) = DocsWordCraftCommand("para.style", JSONObject().put("style", name))

        /** A font family; null (the style's font) has no WordCraft command. */
        fun font(family: String?): DocsWordCraftCommand? = family?.let { DocsWordCraftCommand("format.font", JSONObject().put("name", it)) }

        /** A size in OOXML half points; null (the style's size) has no WordCraft command. */
        fun size(halfPoints: Int?): DocsWordCraftCommand? = halfPoints?.let { DocsWordCraftCommand("format.size", JSONObject().put("size", it / 2.0)) }

        /** A font colour (`RRGGBB`); null is automatic. */
        fun color(hex: String?) = DocsWordCraftCommand("format.color", JSONObject().put("color", hex ?: "auto"))

        private val HIGHLIGHTS = mapOf(
            "green" to "brightGreen", "cyan" to "turquoise", "magenta" to "pink", "lightGray" to "gray25",
            "darkGray" to "gray50", "darkCyan" to "teal", "darkMagenta" to "violet",
        )

        /** An OOXML highlight name (the editor's palette); null removes the highlight. */
        fun highlight(name: String?) = DocsWordCraftCommand("format.highlight", JSONObject().put("color", name?.let { HIGHLIGHTS[it] ?: it } ?: "none"))

        val CLEAR_FORMATTING get() = DocsWordCraftCommand("format.clear")
        val PAGE_BREAK get() = DocsWordCraftCommand("insert.pageBreak")

        /** The editor's table commands (the ribbon's Table tab) on WordCraft's table at the caret. */
        fun table(command: com.usesenko.app.office.editor.OfficeEditorModel.TableCommand) = DocsWordCraftCommand(
            when (command) {
                com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.INSERT_ROW_ABOVE -> "table.insertRowAbove"
                com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.INSERT_ROW_BELOW -> "table.insertRowBelow"
                com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.INSERT_COLUMN_LEFT -> "table.insertColumnLeft"
                com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.INSERT_COLUMN_RIGHT -> "table.insertColumnRight"
                com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.DELETE_ROW -> "table.deleteRow"
                com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.DELETE_COLUMN -> "table.deleteColumn"
                com.usesenko.app.office.editor.OfficeEditorModel.TableCommand.DELETE_TABLE -> "table.deleteTable"
            },
        )

        fun table(rows: Int, columns: Int) = DocsWordCraftCommand("insert.table", JSONObject().put("rows", rows).put("cols", columns))

        /** A picture from its bytes (never a path: Senko refuses those), [width] in points. */
        fun picture(data: ByteArray, width: Double, alt: String? = null): DocsWordCraftCommand {
            val params = JSONObject().put("data", java.util.Base64.getEncoder().encodeToString(data)).put("width", width)
            if (alt != null) params.put("alt", alt)
            return DocsWordCraftCommand("insert.picture", params)
        }
    }
}

/**
 * The selection highlight from WordCraft's carets at its two ends (`WD_HIT` has no selection rects yet): the first
 * line from its caret to the column's right, the last from the column's left to its caret, whole column bands between.
 */
object DocsSelectionRects {
    /** WordCraft's own rectangles (`WD_HIT` with anchor and focus): `{"rects":[{"page","x","y","width","height"}]}`. */
    fun parse(json: JSONObject?): List<Pair<Int, DocsRect>> {
        val rects = json?.optJSONArray("rects") ?: return emptyList()
        return (0 until rects.length()).mapNotNull { i ->
            val r = rects.optJSONObject(i) ?: return@mapNotNull null
            val page = r.opt("page") as? Int ?: return@mapNotNull null
            if (!r.has("x") || !r.has("y") || !r.has("width") || !r.has("height")) return@mapNotNull null
            page to DocsRect(r.getDouble("x").toFloat(), r.getDouble("y").toFloat(), r.getDouble("width").toFloat(), r.getDouble("height").toFloat())
        }
    }

    fun rects(a: DocsCaret, b: DocsCaret, column: Pair<Float, Float>, margins: Pair<Float, Float>): List<Pair<Int, DocsRect>> {
        val aFirst = a.page < b.page || (a.page == b.page && a.top <= b.top)
        val first = if (aFirst) a else b
        val last = if (aFirst) b else a
        val (left, right) = column
        fun band(page: Int, y0: Float, y1: Float) = if (y1 > y0) page to DocsRect(left, y0, right - left, y1 - y0) else null
        if (first.page == last.page && abs(first.top - last.top) < 0.5f) {
            val x0 = min(first.x, last.x)
            return listOf(first.page to DocsRect(x0, first.top, max(first.x, last.x) - x0, max(first.height, last.height)))
        }
        val out = mutableListOf(first.page to DocsRect(first.x, first.top, max(0f, right - first.x), first.height))
        if (first.page == last.page) {
            band(first.page, first.top + first.height, last.top)?.let(out::add)
        } else {
            band(first.page, first.top + first.height, margins.second)?.let(out::add)
            for (page in first.page + 1 until last.page) band(page, margins.first, margins.second)?.let(out::add)
            band(last.page, margins.first, last.top)?.let(out::add)
        }
        out += last.page to DocsRect(left, last.top, max(0f, last.x - left), last.height)
        return out
    }
}

/** The canvas's accessibility (TalkBack), D2 build-out. iOS: DocsAccessibility. */
object DocsAccessibility {
    /** The heading level a paragraph style gives (`Heading1`…`Heading9`, "Heading 1", Title = 1), or null for body text. */
    fun headingLevel(style: String?): Int? {
        val name = style?.replace(" ", "")?.lowercase() ?: return null
        if (name == "title") return 1
        if (!name.startsWith("heading")) return null
        return name.removePrefix("heading").toIntOrNull()?.takeIf { it in 1..9 }
    }
}

/**
 * WordCraft's paragraph and character state in the Docs model's words, for the chrome's toggles (D2: the format sheet,
 * the ribbon and the keyboard bar show what WordCraft has at the caret). iOS: DocsParagraphState in DocsCanvasModel.swift.
 */
/** A list's kind as the chrome shows it (Bullets or Numbering). iOS: DocsListKind. */
enum class DocsListKind { BULLET, NUMBER }

object DocsParagraphState {
    /** WordCraft's `Align` ("left", "center", "right", "justify", "distribute") as the Docs model's `w:jc` ("both" for justify). */
    fun align(wordcraft: String?): String? = if (wordcraft == "justify") "both" else wordcraft

    /** A list level's OOXML number format: bullets, else a numbered list. */
    fun listKind(format: String?): DocsListKind? = when (format) {
        null -> null
        "bullet" -> DocsListKind.BULLET
        else -> DocsListKind.NUMBER
    }

    fun vertAlign(superscript: Boolean, subscript: Boolean): String? = when {
        superscript -> "superscript"
        subscript -> "subscript"
        else -> null
    }

    /** WordCraft's size in points as half points. */
    fun halfPoints(points: Double?): Int? = points?.let { Math.round(it * 2).toInt() }
}

/**
 * The body as one text for the IME and TalkBack (review I-7, I-8; iOS: DocsTextIndex): each paragraph's text then one
 * "\n"; a table is one U+FFFC. Offsets are UTF-16 units; WordCraft's positions count UTF-8 bytes in a paragraph.
 * Positions inside a table map to the table. Only the body; headers and notes aren't indexed.
 */
class DocsTextIndex(blocks: org.json.JSONArray?) {
    private class Block(val index: Int, val text: String?, val start: Int, val length: Int)

    private val blocks: List<Block>
    /** The whole text. */
    val text: String
    val length: Int get() = text.length
    /** The body has a table (a double tap may be on a column border). */
    val hasTable: Boolean get() = blocks.any { it.text == null }

    init {
        val list = mutableListOf<Block>()
        val whole = StringBuilder()
        var start = 0
        for (i in 0 until (blocks?.length() ?: 0)) {
            val block = blocks!!.optJSONObject(i) ?: continue
            val paragraph = block.optString("type") == "paragraph"
            val content = if (paragraph) block.optString("text") else null
            if (list.isNotEmpty()) whole.append('\n')
            whole.append(content ?: "\uFFFC")
            val length = content?.length ?: 1
            list += Block(block.optInt("index", i), content, start, length)
            start += length + 1
        }
        this.blocks = list
        text = whole.toString()
    }

    /**
     * The blocks (their WordCraft indexes) that differ from [old], from the first change to the last: what an edit
     * inserted or replaced. A deletion gives the block now where it was (the last one at the end). Null when nothing
     * changed (Task 7: the page shows Senko's edit above the collapsed panel).
     */
    fun changedBlocks(old: DocsTextIndex): IntRange? {
        val a = old.blocks.map { it.text }
        val b = blocks.map { it.text }
        var start = 0
        while (start < a.size && start < b.size && a[start] == b[start]) start++
        if (start == a.size && start == b.size) return null
        var endA = a.size - 1
        var endB = b.size - 1
        while (endA >= start && endB >= start && a[endA] == b[endB]) { endA--; endB-- }
        if (endB < start) {
            val at = blocks.getOrNull(minOf(start, blocks.size - 1)) ?: return null
            return at.index..at.index
        }
        return blocks[start].index..blocks[endB].index
    }

    /** The body's paragraphs, in order (tables left out). */
    val paragraphTexts: List<String> get() = blocks.mapNotNull { it.text }

    fun offset(pos: DocsPos): Int {
        if (pos.story != DocsStory.Body) return 0
        val top = pos.path.firstOrNull() ?: return 0
        val block = blocks.firstOrNull { it.index == top } ?: blocks.lastOrNull { it.index < top } ?: return 0
        val content = block.text
        if (content == null || pos.path.size != 1 || block.index != top) return block.start
        val utf8 = content.toByteArray(Charsets.UTF_8)
        val prefix = String(utf8, 0, pos.off.coerceIn(0, utf8.size), Charsets.UTF_8)
        return block.start + prefix.length
    }

    fun position(offset: Int): DocsPos {
        val first = blocks.firstOrNull() ?: return DocsPos(listOf(0), 0)
        val at = offset.coerceIn(0, length)
        val block = blocks.lastOrNull { it.start <= at } ?: first
        val content = block.text ?: return DocsPos(listOf(block.index), 0)
        val units = (at - block.start).coerceIn(0, block.length)
        return DocsPos(listOf(block.index), content.substring(0, units).toByteArray(Charsets.UTF_8).size)
    }

    fun text(from: Int, to: Int): String = text.substring(minOf(from, to).coerceIn(0, length), maxOf(from, to).coerceIn(0, length))
}
