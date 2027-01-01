package com.usesenko.app.office.docs.editor

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.text.InputType
import android.view.GestureDetector
import android.view.InputDevice
import android.view.PointerIcon
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.ScaleGestureDetector
import android.view.ViewConfiguration
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import android.content.ClipData
import android.content.ClipboardManager
import android.view.ActionMode
import android.view.Menu
import android.view.MenuItem
import android.widget.OverScroller
import androidx.lifecycle.findViewTreeLifecycleOwner
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * The WordCraft canvas (spec §7.3 D2: the Docs editor's page; iOS: DocsCanvasView.swift): pages drawn from `WD_PAGE` raster
 * tiles in Docs' page view, the caret and selection from WordCraft's carets, and text input through an
 * [InputConnection] with the IME's composing text kept here until it is committed.
 *
 * The engine is never called on the main thread, so the view draws what the session last read and sends taps, drags
 * and keys to the session, which calls the engine in order and reports back ([DocsCanvasSession.onUpdate]). Android
 * gives no free selection handles for a custom View: long-press-and-drag selects, and the floating edit menu (Cut,
 * Copy, Paste, Select All) shows over the selection.
 *
 * Pinch to zoom (from the fit to the view's width to 3x it, [DocsZoom]) scales the page view around the fingers' centre:
 * while pinching the tiles drawn so far are stretched; when the pinch ends they are drawn again, sharp, at the new scale
 * (the old ones stay under them until the view is covered). Zoomed in the pages scroll sideways too. A two-finger double
 * tap goes back to the fit; a one-finger double tap still selects a word.
 */
@SuppressLint("ViewConstructor")
class DocsCanvasView(context: Context, val session: DocsCanvasSession) : View(context) {
    /** Hardware-keyboard shortcuts, as the Docs editor runs them (OfficeKeys through the model); true when handled. */
    var onShortcut: (KeyEvent) -> Boolean = { false }

    private val density = resources.displayMetrics.density
    private var geometry = DocsPageGeometry(emptyList(), 0f, density)
    /**
     * Make Larger and Make Smaller (D2 build-out) and pinch to zoom: the user's scale over the page view's fit. The
     * session keeps it while the document is open ([DocsCanvasSession.zoom]).
     */
    var userScale = session.zoom
        private set
    /** How pages are cut into tiles at the scale they are drawn at ([tileScale]). */
    private var grid = DocsTileGrid.STANDARD
    /** A tile drawn at an earlier zoom: shown, stretched, under the new ones until those cover the view. */
    private class Retired(val page: Int, val area: DocsRect, val bitmap: Bitmap)
    private val previous = mutableListOf<Retired>()
    /** Bumped when the grid changes: a raster asked for under an older grid is dropped. */
    private var generation = 0
    /** A pinch is under way: the tiles drawn so far are stretched and none are drawn until it ends. */
    private var pinching = false
    private var pinchAnchor: DocsPagePoint? = null
    private var pinchStart = 1f
    /** Two or more fingers are down: the one-finger gestures wait until all are lifted. */
    private var multiTouch = false
    private var lastFocus: Pair<Float, Float>? = null
    private var twoFingerDown: Long? = null
    private var twoFingerFrom: Pair<Float, Float>? = null
    private var twoFingerMoved = false
    private val twoFingerTaps = DocsTwoFingerTaps()
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private val tiles = HashMap<DocsTileKey, Bitmap>()
    /** Stale tiles stay on screen until their new raster lands (no white flash while typing). */
    private val stale = HashMap<DocsTileKey, Bitmap>()
    private val pending = HashMap<DocsTileKey, Int>()
    private val versions = HashMap<DocsTileKey, Int>()
    private var tileScale = 0f
    private val composition = DocsComposition()
    private val scroller = OverScroller(context)
    private var dragStart: DocsPagePoint? = null
    private var caretOn = true

    private val pagePaint = Paint()
    // style: exception (Document and canvas content: the page's drop shadow on the canvas)
    private val shadowPaint = Paint().apply { color = Color.argb(30, 0, 0, 0) }
    private val bitmapPaint = Paint(Paint.FILTER_BITMAP_FLAG)
    // style: exception (Document and canvas content: the text selection drawn on the page)
    private val selectionPaint = Paint().apply { color = Color.argb(72, 0xD9, 0x6B, 0x3D) }
    // style: exception (Document and canvas content: the caret drawn on the page)
    private val caretPaint = Paint().apply { color = Color.rgb(0xCC, 0x54, 0x21) }
    private val composingPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    /** The selected picture's frame and its corner resize handle (review I-9). */
    private val pictureFramePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        // style: exception (Document and canvas content: a selected picture's frame on the page)
        color = Color.rgb(0xCC, 0x54, 0x21)
    }
    // style: exception (Document and canvas content: a selected picture's resize handle on the page)
    private val handlePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.rgb(0xCC, 0x54, 0x21) }
    private val handleRing = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = Color.WHITE
    }
    /** The width a resize drag shows before it is applied (view pixels); where the drag started. */
    private var resizePreview: Float? = null
    private var resizeFrom: Float? = null

    /**
     * The editor's bars over the canvas (edge to edge) in pixels: the chrome above the page and below it. The pages fit
     * between them at rest and pass under them when scrolled or zoomed (iOS: the scroll view's content insets).
     */
    private var barInsets = DocsInsets()
    /** The page column's width on a wide window, in pixels (the pages fit to it at rest); null: the view's width. */
    private var columnWidth: Float? = null
    /** The view and its insets as last laid out. */
    private var viewport = DocsViewport(0f, 0f)
    /** Not laid out yet: the first layout starts at rest (the first page below the top chrome). */
    private var placed = false

    init {
        isFocusable = true
        isFocusableInTouchMode = true
        // The page draws its own caret and selection: no system focus highlight over it (keyboard navigation, focus()).
        defaultFocusHighlightEnabled = false
        tag = TAG
        session.onUpdate = { apply(it) }
        session.commitComposition = { commitComposition() }
    }

    private val blink = object : Runnable {
        override fun run() {
            caretOn = !caretOn
            invalidate()
            postDelayed(this, 530)
        }
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        postDelayed(blink, 530)
        accessibility?.addTouchExplorationStateChangeListener(touchExploration)
        session.wantsParagraphs = accessibility?.isTouchExplorationEnabled == true
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(blink)
        accessibility?.removeTouchExplorationStateChangeListener(touchExploration)
        super.onDetachedFromWindow()
    }

    // Layout and tiles

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        // The keyboard takes the view's foot: a caret that showed stays in view.
        val caretShown = placed && caretShows()
        relayout()
        if (caretShown && !caretShows()) revealCaret()
    }

    /** The viewport the view's size, the bars' insets and the page column give now. */
    private fun currentViewport(): DocsViewport {
        val w = width.toFloat()
        val side = columnWidth?.let { max(0f, (w - it) / 2) } ?: 0f
        return DocsViewport(w, height.toFloat(), barInsets.copy(left = side, right = side))
    }

    /**
     * The bars' heights over the canvas changed ([top]: the chrome above the page, [bottom]: below it, keyboard and
     * navigation bar included), in pixels: the title row hiding, find or the agent banner showing, Ask Senko's sheet, the
     * keyboard animating. The content keeps its place under the top chrome; a caret that showed is kept clear of them.
     */
    fun setBarInsets(top: Float, bottom: Float) {
        if (top == barInsets.top && bottom == barInsets.bottom) return
        val caretShown = caretShows()
        barInsets = barInsets.copy(top = top, bottom = bottom)
        val old = viewport
        viewport = currentViewport()
        if (!placed) {
            invalidate()
            return
        }
        val (x, y) = viewport.follow(old, scrollX.toFloat(), scrollY.toFloat(), geometry)
        scrollTo(x.roundToInt(), y.roundToInt())
        if (caretShown && !caretShows()) revealCaret()
        requestVisibleTiles()
        invalidate()
    }

    /** The page column's width in pixels on a wide window (null: the view's): the pages fit to it, gray beside it. */
    fun setPageColumnWidth(pixels: Float?) {
        if (pixels == columnWidth) return
        columnWidth = pixels
        if (width > 0) relayout()
    }

    /** The bars' insets and the gutter beside the page column now, in pixels (tests). */
    val contentInsets: DocsInsets get() = viewport.insets

    /** The width the pages fit to at rest, in pixels: the page column's (tests). */
    val fitWidth: Float get() = viewport.fitWidth

    /** Whether the caret shows between the bars (focused or not). */
    private fun caretShows(): Boolean {
        val caret = session.focusCaret ?: return false
        if (caret.page >= geometry.pages.size) return false
        return viewport.shows(geometry.viewRect(DocsRect(caret.x, caret.top, 0f, caret.height), caret.page), scrollX.toFloat(), scrollY.toFloat())
    }

    private fun relayout() {
        val old = geometry
        val oldViewport = viewport
        viewport = currentViewport()
        geometry = DocsPageGeometry(session.pages, viewport.fitWidth, density, userScale)
        // While pinching, the tiles drawn so far are stretched; at its end they are drawn again at the new scale.
        if (!pinching) {
            // Pixels per point: the geometry's zoom already is (it is in view pixels).
            val scale = geometry.zoom
            if (scale != tileScale) {
                retireTiles(old)
                grid = DocsTileGrid(scale)
            }
            tileScale = scale
        }
        previous.removeAll { it.page >= session.pages.size }
        if (!placed && width > 0 && height > 0) {
            // The first layout: at rest, the first page below the top chrome.
            placed = true
            scrollTo(viewport.minScrollX.roundToInt(), viewport.minScrollY.roundToInt())
        } else {
            val (x, y) = viewport.follow(oldViewport, scrollX.toFloat(), scrollY.toFloat(), geometry)
            scrollTo(x.roundToInt(), y.roundToInt())
        }
        requestVisibleTiles()
        invalidate()
    }

    /** The view's area in content pixels (scrolled). */
    private fun window(): DocsRect = DocsRect(scrollX.toFloat(), scrollY.toFloat(), width.toFloat(), height.toFloat())

    private fun DocsRect.meets(other: DocsRect) = x < other.right && right > other.x && y < other.bottom && bottom > other.y

    /**
     * The zoom changed: the tiles drawn at the old one ([old]'s layout) stay on screen, stretched, under the new ones until
     * those cover the view, so the page never goes blank; those off screen go now.
     */
    private fun retireTiles(old: DocsPageGeometry) {
        generation++
        val window = window()
        previous.removeAll { it.page >= old.pages.size || !old.viewRect(it.area, it.page).meets(window) }
        for ((key, bitmap) in tiles + stale) {
            if (key.page >= old.pages.size) continue
            val area = old.tileArea(key, grid)
            if (old.viewRect(area, key.page).meets(window)) previous += Retired(key.page, area, bitmap)
        }
        tiles.clear()
        stale.clear()
        pending.clear()
        versions.clear()
    }

    /** Takes the old zoom's tiles away once the new ones cover the view. */
    private fun dropPreviousWhenCovered() {
        if (previous.isEmpty()) return
        val w = window()
        if (geometry.tiles(w.y, w.bottom, grid, w.x, w.right).all { tiles.containsKey(it) }) previous.clear()
    }

    /** Keeps the tiles held within [DocsTileCache.MAX_PIXELS], dropping those farthest from the view first. */
    private fun evictTiles() {
        val held = (tiles + stale).filterKeys { it.page < geometry.pages.size }
        val entries = held.map { (key, bitmap) ->
            DocsTileCache.Entry(key, geometry.viewRect(geometry.tileArea(key, grid), key.page), bitmap.width.toLong() * bitmap.height)
        }
        for (key in DocsTileCache.evicted(entries, window())) {
            tiles.remove(key)
            stale.remove(key)
        }
    }

    /** The pixels per page point the tiles on screen are drawn at (tests). */
    val tilePixelScale: Float get() = tileScale

    /** The tiles held in memory now, and those of an earlier zoom still shown (tests). */
    val cachedTileCount: Pair<Int, Int> get() = (tiles.size + stale.size) to previous.size

    /** The pages' zoom on screen in view pixels per page point (the fit, times the user's scale). */
    val pageZoom: Float get() = geometry.zoom

    private fun minScroll(): Int = viewport.minScrollY.roundToInt()
    private fun minScrollX(): Int = viewport.minScrollX.roundToInt()
    private fun maxScroll(): Int = viewport.maxScrollY(geometry).roundToInt()
    private fun maxScrollX(): Int = viewport.maxScrollX(geometry).roundToInt()

    /** Scrolls to ([x], [y]) kept within the limits (the content and the bars' insets), and asks for the tiles it shows. */
    private fun scrollClamped(x: Float, y: Float) {
        scrollTo(x.roundToInt().coerceIn(minScrollX(), maxScrollX()), y.roundToInt().coerceIn(minScroll(), maxScroll()))
        requestVisibleTiles()
    }

    // The scroll the platform reads (scroll bars, accessibility's scrollable): the content with the insets around it.
    override fun computeVerticalScrollRange(): Int = (geometry.contentHeight + viewport.insets.top + viewport.insets.bottom).roundToInt()
    override fun computeVerticalScrollOffset(): Int = scrollY - minScroll()
    override fun computeVerticalScrollExtent(): Int = height
    override fun computeHorizontalScrollRange(): Int = (geometry.contentWidth + viewport.insets.left + viewport.insets.right).roundToInt()
    override fun computeHorizontalScrollOffset(): Int = scrollX - minScrollX()
    override fun computeHorizontalScrollExtent(): Int = width

    /** Scales the pages by [factor] within the user scale's range; false at a limit. */
    fun scale(factor: Float): Boolean {
        val next = DocsPageGeometry.clampedScale(userScale * factor)
        if (next == userScale) return false
        userScale = next
        session.zoom = next
        relayout()
        revealCaret()
        return true
    }

    // Pinch to zoom

    /**
     * Zooms to [scale] (within the pinch's range) keeping what is at ([x], [y]) (this view's coordinates) where it is on
     * screen, and draws the tiles again at the new scale: the two-finger double tap, and tests.
     */
    fun zoomTo(scale: Float, x: Float, y: Float) {
        val anchor = geometry.location(x + scrollX, y + scrollY) ?: return
        applyZoom(DocsZoom.pinched(scale, userScale), anchor, x, y)
        session.zoom = userScale
    }

    /** Lays the pages out at [scale] and scrolls so [anchor] is at ([x], [y]) of the view. */
    private fun applyZoom(scale: Float, anchor: DocsPagePoint, x: Float, y: Float) {
        userScale = scale
        relayout()
        val (sx, sy) = DocsZoom.scroll(anchor, x, y, geometry, viewport)
        scrollTo(sx.roundToInt(), sy.roundToInt())
        requestVisibleTiles()
        invalidate()
    }

    private val scaleDetector = ScaleGestureDetector(context, object : ScaleGestureDetector.SimpleOnScaleGestureListener() {
        override fun onScaleBegin(detector: ScaleGestureDetector): Boolean {
            val anchor = geometry.location(detector.focusX + scrollX, detector.focusY + scrollY) ?: return false
            editMenu?.finish()
            scroller.forceFinished(true)
            pinchAnchor = anchor
            pinchStart = userScale
            pinching = true
            twoFingerMoved = true
            return true
        }

        override fun onScale(detector: ScaleGestureDetector): Boolean {
            val anchor = pinchAnchor ?: return false
            applyZoom(DocsZoom.pinched(userScale * detector.scaleFactor, pinchStart), anchor, detector.focusX, detector.focusY)
            return true
        }

        override fun onScaleEnd(detector: ScaleGestureDetector) {
            val anchor = pinchAnchor ?: return
            pinchAnchor = null
            pinching = false
            // Drawn again, sharp, at the scale the pinch ended at.
            applyZoom(userScale, anchor, detector.focusX, detector.focusY)
            session.zoom = userScale
        }
    }).apply {
        // A double tap selects a word: no one-finger quick scale.
        isQuickScaleEnabled = false
    }

    /** The centre of the fingers down, leaving out the one [event] lifts. */
    private fun focus(event: MotionEvent): Pair<Float, Float> {
        val lifting = if (event.actionMasked == MotionEvent.ACTION_POINTER_UP) event.actionIndex else -1
        var x = 0f
        var y = 0f
        var n = 0
        for (i in 0 until event.pointerCount) if (i != lifting) {
            x += event.getX(i)
            y += event.getY(i)
            n++
        }
        return if (n == 0) event.x to event.y else (x / n) to (y / n)
    }

    /**
     * Two fingers: a pinch zooms (and scrolls with the fingers' centre), a two-finger drag scrolls, a two-finger double tap
     * goes back to the fit. True while it has the touch (until every finger is lifted).
     */
    private fun multiTouchEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_DOWN) multiTouch = false
        scaleDetector.onTouchEvent(event)
        when (event.actionMasked) {
            MotionEvent.ACTION_POINTER_DOWN -> {
                if (!multiTouch) {
                    multiTouch = true
                    dragStart = null
                    parent?.requestDisallowInterceptTouchEvent(true)
                    // The one-finger gestures (tap, long press, scroll) stop.
                    val cancel = MotionEvent.obtain(event).apply { action = MotionEvent.ACTION_CANCEL }
                    gestures.onTouchEvent(cancel)
                    cancel.recycle()
                }
                if (event.pointerCount == 2) {
                    twoFingerDown = event.eventTime
                    twoFingerFrom = focus(event)
                    twoFingerMoved = false
                } else {
                    twoFingerMoved = true
                }
                lastFocus = focus(event)
            }
            MotionEvent.ACTION_MOVE -> if (multiTouch) {
                val now = focus(event)
                twoFingerFrom?.let { (fx, fy) -> if (kotlin.math.hypot(now.first - fx, now.second - fy) > touchSlop) twoFingerMoved = true }
                val last = lastFocus
                if (!pinching && last != null) scrollClamped(scrollX + last.first - now.first, scrollY + last.second - now.second)
                lastFocus = now
            }
            MotionEvent.ACTION_POINTER_UP -> if (multiTouch) {
                val down = twoFingerDown
                if (event.pointerCount == 2 && down != null) {
                    val (x, y) = focus(event)
                    if (twoFingerTaps.tap(down, event.eventTime, twoFingerMoved)) zoomTo(DocsZoom.FIT, x, y)
                }
                twoFingerDown = null
                lastFocus = focus(event)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> if (multiTouch) {
                multiTouch = false
                lastFocus = null
                twoFingerFrom = null
                return true
            }
        }
        return multiTouch
    }

    private fun requestVisibleTiles() {
        if (session.pages.isEmpty() || tileScale <= 0f || height == 0 || pinching) return
        val owner = findViewTreeLifecycleOwner() ?: return
        // The view, half a view above and below it and a quarter beside it (zoomed in, the page scrolls sideways).
        val top = scrollY - height / 2f
        val bottom = scrollY + height * 1.5f
        val left = scrollX - width / 4f
        val right = scrollX + width * 1.25f
        val grid = grid
        val generation = generation
        for (key in geometry.tiles(top, bottom, grid, left, right)) {
            val version = versions[key] ?: 0
            if (tiles.containsKey(key) || pending[key] == version) continue
            pending[key] = version
            val area = geometry.tileArea(key, grid)
            val scale = tileScale
            owner.lifecycleScope.launch {
                val bitmap = try { session.tile(key, area, scale) } catch (e: Exception) { null }
                // A raster asked for at another zoom is dropped (its key means another area now).
                if (generation != this@DocsCanvasView.generation || pending[key] != version) return@launch
                pending.remove(key)
                if (version != (versions[key] ?: 0) || bitmap == null || key.page >= geometry.pages.size) return@launch
                stale.remove(key)
                tiles[key] = bitmap
                dropPreviousWhenCovered()
                evictTiles()
                invalidate()
            }
        }
    }

    private fun dropTiles(keys: Set<DocsTileKey>) {
        for (key in keys) {
            versions[key] = (versions[key] ?: 0) + 1
            val bitmap = tiles.remove(key) ?: continue
            if (key.page < session.pages.size) stale[key] = bitmap
        }
        stale.keys.removeAll { it.page >= session.pages.size }
    }

    // TalkBack (D2 build-out, review I-7): one virtual node per line while touch exploration is on; a heading's first line
    // is marked as a heading (TalkBack's heading navigation), activating a line puts the caret at its start and its
    // action at its end. The host is the editable text (its text and selection, ACTION_SET_SELECTION) and offers Make
    // Larger and Make Smaller.

    /** The lines TalkBack sees, in order: (paragraph, line, whether it is the paragraph's first). */
    private class AccessibleLine(val paragraph: DocsCanvasSession.Paragraph, val line: DocsCanvasSession.Line, val first: Boolean)

    private fun accessibleLines(): List<AccessibleLine> = session.paragraphs.flatMap { paragraph ->
        val lines = paragraph.lines.ifEmpty {
            listOf(DocsCanvasSession.Line(paragraph.first.page, DocsRect(session.column.first, paragraph.first.top, 0f,
                paragraph.last.top + paragraph.last.height - paragraph.first.top), 0, paragraph.text.toByteArray().size, paragraph.text))
        }
        lines.mapIndexed { i, line -> AccessibleLine(paragraph, line, i == 0) }
    }

    private val accessibility = context.getSystemService(android.view.accessibility.AccessibilityManager::class.java)
    private val touchExploration = android.view.accessibility.AccessibilityManager.TouchExplorationStateChangeListener { on ->
        session.wantsParagraphs = on
    }

    private val provider = object : android.view.accessibility.AccessibilityNodeProvider() {
        override fun createAccessibilityNodeInfo(virtualViewId: Int): android.view.accessibility.AccessibilityNodeInfo? {
            if (virtualViewId == HOST_VIEW_ID) {
                val info = android.view.accessibility.AccessibilityNodeInfo.obtain(this@DocsCanvasView)
                onInitializeAccessibilityNodeInfo(info)
                accessibleLines().indices.forEach { info.addChild(this@DocsCanvasView, it) }
                // The editable text TalkBack edits: its text and selection, and ACTION_SET_SELECTION (review I-7).
                info.className = android.widget.EditText::class.java.name
                info.isEditable = true
                info.text = session.textIndex.text
                val (start, end) = selectionOffsets()
                info.setTextSelection(start, end)
                info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction.ACTION_SET_SELECTION)
                info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(com.usesenko.app.R.id.docs_make_larger, context.getString(com.usesenko.app.R.string.docs_make_larger)))
                info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(com.usesenko.app.R.id.docs_make_smaller, context.getString(com.usesenko.app.R.string.docs_make_smaller)))
                return info
            }
            val entry = accessibleLines().getOrNull(virtualViewId) ?: return null
            val info = android.view.accessibility.AccessibilityNodeInfo.obtain(this@DocsCanvasView, virtualViewId)
            info.setParent(this@DocsCanvasView)
            info.packageName = context.packageName
            info.className = android.widget.TextView::class.java.name
            info.text = entry.line.text
            if (entry.first && entry.paragraph.heading != null && android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.P) {
                info.isHeading = true
            }
            info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction(com.usesenko.app.R.id.docs_caret_line_end,
                context.getString(com.usesenko.app.R.string.docs_caret_line_end)))
            val bounds = lineBounds(entry.line)
            info.setBoundsInParent(bounds)
            val location = IntArray(2).also { getLocationOnScreen(it) }
            info.setBoundsInScreen(android.graphics.Rect(bounds).apply { offset(location[0], location[1]) })
            // A line under the bars doesn't show: only the part of the view between them does.
            val u = viewport.uncovered
            info.isVisibleToUser = android.graphics.Rect(0, u.y.roundToInt(), width, u.bottom.roundToInt()).intersect(android.graphics.Rect(bounds))
            info.isFocusable = true
            info.isClickable = true
            info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction.ACTION_CLICK)
            info.addAction(android.view.accessibility.AccessibilityNodeInfo.AccessibilityAction.ACTION_ACCESSIBILITY_FOCUS)
            return info
        }

        override fun performAction(virtualViewId: Int, action: Int, arguments: android.os.Bundle?): Boolean {
            if (virtualViewId == HOST_VIEW_ID) {
                return when (action) {
                    com.usesenko.app.R.id.docs_make_larger -> scale(1.25f)
                    com.usesenko.app.R.id.docs_make_smaller -> scale(0.8f)
                    android.view.accessibility.AccessibilityNodeInfo.ACTION_SET_SELECTION -> {
                        val start = arguments?.getInt(android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, -1) ?: -1
                        val end = arguments?.getInt(android.view.accessibility.AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, start) ?: start
                        if (start < 0) return false
                        focusAndShowKeyboard()
                        session.selectOffsets(start, end)
                        true
                    }
                    else -> performAccessibilityAction(action, arguments)
                }
            }
            val entry = accessibleLines().getOrNull(virtualViewId) ?: return false
            return when (action) {
                android.view.accessibility.AccessibilityNodeInfo.ACTION_CLICK -> {
                    focusAndShowKeyboard()
                    session.placeCaret(entry.paragraph.block, entry.line.start)
                    true
                }
                com.usesenko.app.R.id.docs_caret_line_end -> {
                    focusAndShowKeyboard()
                    session.placeCaret(entry.paragraph.block, entry.line.end)
                    true
                }
                android.view.accessibility.AccessibilityNodeInfo.ACTION_ACCESSIBILITY_FOCUS -> {
                    sendAccessibilityEvent(virtualViewId, android.view.accessibility.AccessibilityEvent.TYPE_VIEW_ACCESSIBILITY_FOCUSED)
                    true
                }
                else -> false
            }
        }
    }

    override fun getAccessibilityNodeProvider(): android.view.accessibility.AccessibilityNodeProvider? =
        if (session.wantsParagraphs) provider else super.getAccessibilityNodeProvider()

    /** A line's bounds in the view (scrolled), across the text column. */
    private fun lineBounds(line: DocsCanvasSession.Line): android.graphics.Rect {
        val (left, right) = session.column
        val r = geometry.viewRect(DocsRect(left, line.rect.y, right - left, line.rect.h), line.page)
        return android.graphics.Rect((r.x - scrollX).roundToInt(), (r.y - scrollY).roundToInt(), (r.right - scrollX).roundToInt(),
            (r.bottom - scrollY).roundToInt())
    }

    private fun sendAccessibilityEvent(virtualViewId: Int, type: Int) {
        val event = android.view.accessibility.AccessibilityEvent.obtain(type)
        event.packageName = context.packageName
        event.setSource(this, virtualViewId)
        parent?.requestSendAccessibilityEvent(this, event)
    }

    private fun apply(update: DocsCanvasUpdate) {
        if (update.pagesChanged || geometry.pages != session.pages) relayout()
        update.invalidate?.let { (page, top) ->
            dropTiles(DocsTileInvalidation.dropped(tiles.keys.toSet(), page, top, session.pages.size, grid.tileHeight))
            revealCaret()
        }
        if (update.reveal) revealCaret()
        update.revealEdit?.let { (first, last) -> revealEdit(first, last) }
        requestVisibleTiles()
        caretOn = true
        invalidate()
        // The IME follows WordCraft's selection (its suggestions and autocorrect read around it; review I-8).
        if (hasFocus()) {
            val (start, end) = selectionOffsets()
            context.getSystemService(InputMethodManager::class.java)?.updateSelection(this, start, end, -1, -1)
        }
    }

    /**
     * Ask Senko's edit into view between the bars (the collapsed panel is the bottom bar), focus or not: from the first
     * changed block's first line to the last's, or from the first line down as far as the room goes (Task 7).
     */
    private fun revealEdit(first: DocsCaret, last: DocsCaret) {
        if (first.page >= geometry.pages.size || last.page >= geometry.pages.size) return
        val top = geometry.viewRect(DocsRect(first.x, first.top, 0f, first.height), first.page)
        val bottom = geometry.viewRect(DocsRect(last.x, last.top, 0f, last.height), last.page)
        val margin = 24 * density
        val span = DocsRect(top.x, top.y, 0f, bottom.bottom - top.y)
        val room = viewport.uncovered.h - 2 * margin
        // Too tall to show whole: from its first line down as far as the room goes.
        val rect = if (span.h <= room) span else DocsRect(top.x, top.y, 0f, maxOf(top.h, room))
        val (x, y) = viewport.reveal(rect, scrollX.toFloat(), scrollY.toFloat(), margin, geometry)
        val target = x.roundToInt() to y.roundToInt()
        if (target == scrollX to scrollY) return
        scrollTo(target.first, target.second)
    }

    /** Scrolls the caret into view between the bars (sideways too, zoomed in). */
    private fun revealCaret() {
        val caret = session.focusCaret ?: return
        if (!hasFocus() || caret.page >= geometry.pages.size) return
        val r = geometry.viewRect(DocsRect(caret.x, caret.top, 0f, caret.height), caret.page)
        val (x, y) = viewport.reveal(r, scrollX.toFloat(), scrollY.toFloat(), 24 * density, geometry)
        val target = x.roundToInt() to y.roundToInt()
        if (target == scrollX to scrollY) return
        scrollTo(target.first, target.second)
        requestVisibleTiles()
    }

    // Drawing

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        pagePaint.color = if (session.dark) DARK_PAPER else Color.WHITE
        for (page in geometry.pages.indices) {
            val f = geometry.frame(page)
            canvas.drawRect(f.x, f.y + density, f.right, f.bottom + density, shadowPaint)
            canvas.drawRect(f.x, f.y, f.right, f.bottom, pagePaint)
        }
        val top = scrollY.toFloat()
        val bottom = top + height
        // An earlier zoom's tiles (stretched) under the new ones while those are drawn.
        for (old in previous) {
            val r = geometry.viewRect(old.area, old.page)
            canvas.drawBitmap(old.bitmap, null, RectF(r.x, r.y, r.right, r.bottom), bitmapPaint)
        }
        for (key in geometry.tiles(top, bottom, grid, scrollX.toFloat(), scrollX.toFloat() + width)) {
            val bitmap = tiles[key] ?: stale[key] ?: continue
            val r = geometry.viewRect(geometry.tileArea(key, grid), key.page)
            canvas.drawBitmap(bitmap, null, RectF(r.x, r.y, r.right, r.bottom), bitmapPaint)
        }
        val a = session.anchorCaret
        val b = session.focusCaret
        if (!session.isCollapsed) {
            // WordCraft's own rectangles; the two-caret approximation only when it gave none.
            val pieces = session.selectionRects.ifEmpty {
                if (a != null && b != null) DocsSelectionRects.rects(a, b, session.column, session.margins) else emptyList()
            }
            for ((page, rect) in pieces) {
                if (page >= geometry.pages.size) continue
                val r = geometry.viewRect(rect, page)
                canvas.drawRect(r.x, r.y, r.right, r.bottom, selectionPaint)
            }
        }
        pictureFrame()?.let { frame ->
            pictureFramePaint.strokeWidth = 1.5f * density
            canvas.drawRect(frame.x, frame.y, frame.right, frame.bottom, pictureFramePaint)
            handleRing.strokeWidth = 2 * density
            canvas.drawCircle(frame.right, frame.bottom, HANDLE_RADIUS * density, handlePaint)
            canvas.drawCircle(frame.right, frame.bottom, HANDLE_RADIUS * density, handleRing)
        }
        if (b != null && b.page < geometry.pages.size) {
            val r = geometry.viewRect(DocsRect(b.x, b.top, 0f, b.height), b.page)
            var x = r.x
            composition.text?.let { text ->
                // The composition, underlined at the caret (the document isn't reflowed around it until commit).
                composingPaint.textSize = r.h * 0.72f
                composingPaint.color = if (session.dark) Color.WHITE else Color.BLACK
                val width = composingPaint.measureText(text)
                pagePaint.color = if (session.dark) DARK_PAPER else Color.WHITE
                canvas.drawRect(x, r.y, x + width + 2 * density, r.bottom, pagePaint)
                canvas.drawText(text, x, r.y + r.h * 0.8f, composingPaint)
                canvas.drawRect(x, r.bottom - 1.5f * density, x + width, r.bottom, composingPaint)
                x += width
            }
            if (hasFocus() && session.isCollapsed && caretOn) canvas.drawRect(x, r.y, x + 2 * density, r.bottom, caretPaint)
        }
    }

    // Scrolling and gestures

    override fun computeScroll() {
        if (scroller.computeScrollOffset()) {
            scrollClamped(scroller.currX.toFloat(), scroller.currY.toFloat())
            postInvalidateOnAnimation()
        }
    }

    private val gestures = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(e: MotionEvent): Boolean {
            scroller.forceFinished(true)
            return true
        }

        override fun onSingleTapUp(e: MotionEvent): Boolean {
            editMenu?.finish()
            focusAndShowKeyboard()
            val p = point(e) ?: return true
            commitComposition()
            session.tap(p.page, p.x, p.y)
            return true
        }

        override fun onDoubleTap(e: MotionEvent): Boolean {
            val p = point(e) ?: return true
            commitComposition()
            session.selectWord(p.page, p.x, p.y)
            showEditMenuWhenIdle()
            return true
        }

        override fun onLongPress(e: MotionEvent) {
            val p = point(e) ?: return
            focusAndShowKeyboard()
            commitComposition()
            dragStart = p
            session.tap(p.page, p.x, p.y)
        }

        override fun onScroll(e1: MotionEvent?, e2: MotionEvent, dx: Float, dy: Float): Boolean {
            // One finger scrolls both ways (sideways too, zoomed in).
            scrollClamped(scrollX + dx, scrollY + dy)
            return true
        }

        override fun onFling(e1: MotionEvent?, e2: MotionEvent, vx: Float, vy: Float): Boolean {
            scroller.fling(scrollX, scrollY, -vx.roundToInt(), -vy.roundToInt(), minScrollX(), maxScrollX(), minScroll(), maxScroll())
            postInvalidateOnAnimation()
            return true
        }
    })

    private fun point(e: MotionEvent): DocsPagePoint? = geometry.pagePoint(e.x + scrollX, e.y + scrollY)

    /** The selected picture's frame in content pixels, in the drag's width while resizing; null when none is selected. */
    private fun pictureFrame(): DocsRect? {
        val picture = session.selectedPicture ?: return null
        if (picture.page >= geometry.pages.size) return null
        val frame = geometry.viewRect(picture.frame, picture.page)
        val width = resizePreview ?: return frame
        return if (frame.w > 0) DocsRect(frame.x, frame.y, width, frame.h * width / frame.w) else frame
    }

    /** A resize drag on the selected picture's corner handle (review I-9); true while it has the touch. */
    private fun resizeTouch(event: MotionEvent): Boolean {
        val x = event.x + scrollX
        val y = event.y + scrollY
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val frame = pictureFrame() ?: return false
                val reach = (HANDLE_RADIUS + 14) * density
                if (kotlin.math.abs(x - frame.right) > reach || kotlin.math.abs(y - frame.bottom) > reach) return false
                resizeFrom = x
                resizePreview = frame.w
                parent?.requestDisallowInterceptTouchEvent(true)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val from = resizeFrom ?: return false
                val picture = session.selectedPicture ?: return false
                val start = geometry.viewRect(picture.frame, picture.page).w
                resizePreview = maxOf(24 * density, start + (x - from))
                invalidate()
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val width = resizePreview ?: return false
                resizePreview = null
                resizeFrom = null
                if (event.actionMasked == MotionEvent.ACTION_UP) {
                    val column = session.column.second - session.column.first
                    session.resizeSelectedPicture(minOf(width / geometry.zoom, column))
                }
                invalidate()
                return true
            }
        }
        return resizeFrom != null
    }

    // The pointer (SPEC "Wide layout, ribbon, shortcuts and pointer" 8; plan rulings 14 and 15)

    /** The editor this page belongs to: its history, and its picture and table commands, for the right-click menu. */
    var officeEditor: com.usesenko.app.office.editor.OfficeEditorModel? = null

    enum class PointerTarget { TEXT, CANVAS, PICTURE, PICTURE_HANDLE }

    /** What is under a pointer at ([x], [y]) in this view: the selected picture's handle or body, a page, or the canvas. */
    fun pointerTarget(x: Float, y: Float): PointerTarget {
        val cx = x + scrollX
        val cy = y + scrollY
        pictureFrame()?.let { frame ->
            if (kotlin.math.hypot(cx - frame.right, cy - frame.bottom) <= HANDLE_HIT_RADIUS * density) return PointerTarget.PICTURE_HANDLE
            if (cx >= frame.x && cx <= frame.right && cy >= frame.y && cy <= frame.bottom) return PointerTarget.PICTURE
        }
        for (page in geometry.pages.indices) {
            val f = geometry.frame(page)
            if (cx >= f.x && cx <= f.right && cy >= f.y && cy <= f.bottom) return PointerTarget.TEXT
        }
        return PointerTarget.CANVAS
    }

    /** A page point (page points) in this view's coordinates. */
    fun viewPoint(x: Float, y: Float, page: Int): Pair<Float, Float> {
        val r = geometry.viewRect(DocsRect(x, y, 0f, 0f), page)
        return (r.x - scrollX) to (r.y - scrollY)
    }

    /** An I-beam over the pages, the diagonal resize pointer over a selected picture's handle, the arrow elsewhere. */
    override fun onResolvePointerIcon(event: MotionEvent, pointerIndex: Int): PointerIcon {
        val type = when (pointerTarget(event.getX(pointerIndex), event.getY(pointerIndex))) {
            PointerTarget.TEXT -> PointerIcon.TYPE_TEXT
            PointerTarget.PICTURE_HANDLE -> PointerIcon.TYPE_TOP_LEFT_DIAGONAL_DOUBLE_ARROW
            PointerTarget.PICTURE, PointerTarget.CANVAS -> PointerIcon.TYPE_ARROW
        }
        return PointerIcon.getSystemIcon(context, type)
    }

    /** The wheel scrolls the pages up and down, over the pages and the canvas alike; a sideways wheel scrolls nothing. */
    override fun onGenericMotionEvent(event: MotionEvent): Boolean {
        if (event.actionMasked == MotionEvent.ACTION_SCROLL && event.isFromSource(InputDevice.SOURCE_CLASS_POINTER)) {
            val vertical = event.getAxisValue(MotionEvent.AXIS_VSCROLL)
            if (vertical != 0f) {
                scroller.forceFinished(true)
                scrollClamped(scrollX.toFloat(), scrollY - vertical * WHEEL_STEP * density)
            }
            return true
        }
        return super.onGenericMotionEvent(event)
    }

    /** Where a primary-button mouse press started: a drag from there selects, as in a text field. */
    private var mouseDrag: DocsPagePoint? = null

    /** A mouse: the secondary button opens the menu, the primary button places the caret and drags a selection. */
    private fun mouseTouch(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (event.isButtonPressed(MotionEvent.BUTTON_SECONDARY)) return secondaryClick(event.x, event.y)
                if (!event.isButtonPressed(MotionEvent.BUTTON_PRIMARY)) return false
                val p = point(event) ?: return false
                editMenu?.finish()
                focusAndShowKeyboard()
                commitComposition()
                mouseDrag = p
                session.tap(p.page, p.x, p.y)
                return true
            }
            MotionEvent.ACTION_MOVE -> {
                val start = mouseDrag ?: return false
                point(event)?.let { session.drag(start, it) }
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                if (mouseDrag == null) return false
                mouseDrag = null
                return true
            }
        }
        return mouseDrag != null
    }

    override fun performContextClick(x: Float, y: Float): Boolean = secondaryClick(x, y) || super.performContextClick(x, y)

    /**
     * A secondary click (plan ruling 15): on the selected picture or its handle, its menu; on the pages the caret moves
     * there (a picture there is selected) unless the click is inside the selection, then the menu opens; on the canvas
     * nothing. The menu has the platform's clipboard actions, the document's Undo and Redo, and the picture's or the
     * table's commands.
     */
    fun secondaryClick(x: Float, y: Float): Boolean {
        when (pointerTarget(x, y)) {
            PointerTarget.PICTURE, PointerTarget.PICTURE_HANDLE -> {
                focusAndShowKeyboard()
                showEditMenu()
                return true
            }
            PointerTarget.TEXT -> {
                focusAndShowKeyboard()
                val p = geometry.pagePoint(x + scrollX, y + scrollY) ?: return false
                if (!selectionContains(p)) {
                    commitComposition()
                    session.tap(p.page, p.x, p.y)
                }
                showEditMenuWhenIdle()
                return true
            }
            PointerTarget.CANVAS -> return false
        }
    }

    /** Whether a page point is inside WordCraft's selection. */
    private fun selectionContains(p: DocsPagePoint): Boolean = !session.isCollapsed && session.selectionRects.any { (page, r) ->
        page == p.page && p.x >= r.x && p.x <= r.right && p.y >= r.y && p.y <= r.bottom
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (resizeTouch(event)) return true
        if (event.isFromSource(InputDevice.SOURCE_MOUSE) && mouseTouch(event)) return true
        // Pinch to zoom, two-finger scrolling and the two-finger double tap (back to the fit).
        if (multiTouchEvent(event)) return true
        val start = dragStart
        if (start != null) {
            point(event)?.let { session.drag(start, it) }
            if (event.actionMasked == MotionEvent.ACTION_UP || event.actionMasked == MotionEvent.ACTION_CANCEL) {
                dragStart = null
                // The selection a press made gets the edit menu (Cut, Copy, Paste), as in a text field.
                if (event.actionMasked == MotionEvent.ACTION_UP) showEditMenuWhenIdle()
            }
            return true
        }
        return gestures.onTouchEvent(event) || super.onTouchEvent(event)
    }

    /** The page takes the focus and shows the keyboard (a tap on the page; Back closing Ask Senko's panel, R7). */
    fun focusAndShowKeyboard() {
        if (!hasFocus()) requestFocus()
        context.getSystemService(InputMethodManager::class.java)?.showSoftInput(this, 0)
    }

    fun hideKeyboard() {
        context.getSystemService(InputMethodManager::class.java)?.hideSoftInputFromWindow(windowToken, 0)
    }

    // Text input

    override fun onCheckIsTextEditor(): Boolean = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
        // Review I-8: suggestions, autocorrect and sentence capitals, as the old EditText had; the IME reads the text
        // around the caret from WordCraft's (getTextBeforeCursor and the rest below).
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_AUTO_CORRECT or
            InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        outAttrs.imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_ACTION_NONE
        val (start, end) = selectionOffsets()
        outAttrs.initialSelStart = start
        outAttrs.initialSelEnd = end
        outAttrs.initialCapsMode = InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
        return Connection()
    }

    /** The IME's calls: composing text stays here (drawn at the caret); a commit runs one insert. */
    inner class Connection : BaseInputConnection(this@DocsCanvasView, false) {
        override fun commitText(text: CharSequence, newCursorPosition: Int): Boolean {
            // Ask Senko holds the document: nothing typed lands or starts a composition (DocsCanvasSession.askLocked).
            if (session.askLocked) return true
            session.insert(composition.commit(text.toString()))
            invalidate()
            return true
        }

        override fun setComposingText(text: CharSequence, newCursorPosition: Int): Boolean {
            if (session.askLocked) return true
            composition.set(text.toString())
            invalidate()
            return true
        }

        override fun finishComposingText(): Boolean {
            commitComposition()
            return true
        }

        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
            repeat(beforeLength) { if (!composition.deleteBackward()) session.backspace() }
            invalidate()
            return true
        }

        override fun sendKeyEvent(event: KeyEvent): Boolean {
            if (event.action == KeyEvent.ACTION_DOWN) handleKey(event)
            return true
        }

        /** Gboard's clipboard row and its Cut / Copy / Paste / Select All. */
        override fun performContextMenuAction(id: Int): Boolean = clipboardAction(id)

        // The text around the caret, from WordCraft's (review I-8): Gboard's suggestions, autocorrect, capitals and
        // word deletion read it.
        override fun getTextBeforeCursor(n: Int, flags: Int): CharSequence {
            val (start, _) = selectionOffsets()
            return session.textIndex.text(maxOf(0, start - n), start)
        }

        override fun getTextAfterCursor(n: Int, flags: Int): CharSequence {
            val (_, end) = selectionOffsets()
            return session.textIndex.text(end, minOf(session.textIndex.length, end + n))
        }

        override fun getSelectedText(flags: Int): CharSequence? {
            val (start, end) = selectionOffsets()
            return if (start == end) null else session.textIndex.text(start, end)
        }

        override fun getCursorCapsMode(reqModes: Int): Int {
            val (start, _) = selectionOffsets()
            return android.text.TextUtils.getCapsMode(session.textIndex.text, start, reqModes)
        }

        override fun getExtractedText(request: android.view.inputmethod.ExtractedTextRequest?, flags: Int): android.view.inputmethod.ExtractedText {
            val (start, end) = selectionOffsets()
            // A window around the selection: a long document isn't sent whole.
            val windowStart = maxOf(0, start - EXTRACT_WINDOW)
            val windowEnd = minOf(session.textIndex.length, end + EXTRACT_WINDOW)
            return android.view.inputmethod.ExtractedText().apply {
                text = session.textIndex.text(windowStart, windowEnd)
                startOffset = windowStart
                partialStartOffset = -1
                partialEndOffset = -1
                selectionStart = start - windowStart
                selectionEnd = end - windowStart
            }
        }

        override fun setSelection(start: Int, end: Int): Boolean {
            commitComposition()
            session.selectOffsets(start, end)
            return true
        }

        override fun setComposingRegion(start: Int, end: Int): Boolean = false
    }

    /** The composition, for tests and the screenshots. */
    val composingText: String? get() = composition.text

    private fun commitComposition() {
        composition.finish()?.let { session.insert(it) }
        invalidate()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent): Boolean = handleKey(event) || super.onKeyDown(keyCode, event)

    // Edit menu and clipboard (review C-1)

    private fun clipboardManager(): ClipboardManager? = context.getSystemService(ClipboardManager::class.java)

    /** Runs an edit-menu or keyboard clipboard action ([android.R.id] ids); false for anything else. */
    fun clipboardAction(id: Int): Boolean {
        val scope = findViewTreeLifecycleOwner()?.lifecycleScope
        when (id) {
            android.R.id.copy -> scope?.launch {
                session.copySelection()?.let { clipboardManager()?.setPrimaryClip(ClipData.newPlainText(null, it)) }
            }
            android.R.id.cut -> scope?.launch {
                session.cutSelection()?.let { clipboardManager()?.setPrimaryClip(ClipData.newPlainText(null, it)) }
            }
            android.R.id.paste, android.R.id.pasteAsPlainText -> {
                commitComposition()
                val item = clipboardManager()?.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0) ?: return true
                val text = item.coerceToText(context)?.toString()
                val html = if (id == android.R.id.paste) item.htmlText else null
                session.paste(DocsCanvasSession.Clipboard(html = html, text = text))
            }
            android.R.id.selectAll -> session.perform(com.usesenko.app.office.core.OfficeCommand.SELECT_ALL)
            else -> return false
        }
        return true
    }

    private var editMenu: ActionMode? = null

    /** The floating edit menu over the selection (or the caret), once the session has read it. */
    private fun showEditMenuWhenIdle() {
        findViewTreeLifecycleOwner()?.lifecycleScope?.launch {
            session.idle()
            showEditMenu()
        }
    }

    fun dismissEditMenu() {
        editMenu?.finish()
    }

    fun showEditMenu() {
        editMenu?.finish()
        editMenu = startActionMode(object : ActionMode.Callback2() {
            override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
                for ((order, item) in editMenuItems().withIndex()) {
                    menu.add(Menu.NONE, item.id, order, item.title).isEnabled = item.enabled
                }
                return true
            }

            override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean = false

            override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean = runEditMenuItem(item.itemId)

            override fun onDestroyActionMode(mode: ActionMode) {
                if (editMenu === mode) editMenu = null
            }

            override fun onGetContentRect(mode: ActionMode, view: View, outRect: android.graphics.Rect) {
                val rects = session.selectionRects.map { (page, r) -> geometry.viewRect(r, page) }
                val caret = session.focusCaret
                val area = when {
                    rects.isNotEmpty() -> DocsRect(rects.minOf { it.x }, rects.minOf { it.y }, rects.maxOf { it.x + it.w } - rects.minOf { it.x },
                        rects.maxOf { it.y + it.h } - rects.minOf { it.y })
                    caret != null -> geometry.viewRect(DocsRect(caret.x, caret.top, 1f, caret.height), caret.page)
                    else -> DocsRect(0f, 0f, width.toFloat(), 1f)
                }
                // Kept between the bars, so the menu never sits over them.
                val u = viewport.uncovered
                val top = (area.y - scrollY).coerceIn(u.y, u.bottom)
                val bottom = (area.y + area.h - scrollY).coerceIn(top, u.bottom)
                outRect.set((area.x - scrollX).roundToInt(), top.roundToInt(), (area.x + area.w - scrollX).roundToInt(), bottom.roundToInt())
            }
        }, ActionMode.TYPE_FLOATING)
    }

    /** One item of the edit menu. */
    class EditMenuItem(val id: Int, val title: String, val enabled: Boolean = true)

    /**
     * The edit menu's items, in order: the clipboard's (Cut and Copy with a selection, Paste with something on the
     * clipboard, Select All), the document's Undo and Redo when they can run, then the selected picture's actions or,
     * in a table, the table's commands (disabled as on the Table tab).
     */
    fun editMenuItems(): List<EditMenuItem> {
        val items = mutableListOf<EditMenuItem>()
        fun add(id: Int, title: Int, enabled: Boolean = true) = items.add(EditMenuItem(id, context.getString(title), enabled))
        if (!session.isCollapsed) {
            add(android.R.id.cut, android.R.string.cut)
            add(android.R.id.copy, android.R.string.copy)
        }
        if (clipboardManager()?.hasPrimaryClip() == true) add(android.R.id.paste, android.R.string.paste)
        add(android.R.id.selectAll, android.R.string.selectAll)
        val editor = officeEditor ?: return items
        if (editor.canUndo) add(MENU_UNDO, com.usesenko.app.R.string.office_undo)
        if (editor.canRedo) add(MENU_REDO, com.usesenko.app.R.string.office_redo)
        if (session.selectedPicture != null) {
            add(MENU_ALT_TEXT, com.usesenko.app.R.string.office_picture_alt_text)
            add(MENU_REPLACE, com.usesenko.app.R.string.office_picture_replace)
            add(MENU_DELETE_PICTURE, com.usesenko.app.R.string.office_picture_delete)
        } else if (session.inTable) {
            com.usesenko.app.office.editor.TABLE_COMMANDS.forEachIndexed { index, entry ->
                add(MENU_TABLE + index, entry.label, editor.canRun(entry.command))
            }
        }
        return items
    }

    /** Whether the edit menu is showing (tests). */
    val editMenuShown: Boolean get() = editMenu != null

    /** Runs the edit menu's item [id] as a tap on it would (tests, and the floating toolbar). */
    fun runEditMenuItem(id: Int): Boolean {
        val handled = clipboardAction(id) || editorAction(id)
        editMenu?.finish()
        return handled
    }

    /** Runs one of [addEditorItems]' items; false for anything else. */
    private fun editorAction(id: Int): Boolean {
        val editor = officeEditor ?: return false
        when (id) {
            MENU_UNDO -> editor.undo()
            MENU_REDO -> editor.redo()
            MENU_ALT_TEXT -> editor.pictureRequest = com.usesenko.app.office.editor.OfficeEditorModel.PictureRequest.AltText
            MENU_REPLACE -> editor.pictureRequest = com.usesenko.app.office.editor.OfficeEditorModel.PictureRequest.Replace(
                com.usesenko.app.office.editor.OfficeEditorModel.PictureSource.PHOTOS)
            MENU_DELETE_PICTURE -> editor.deleteImage()
            in MENU_TABLE until MENU_TABLE + com.usesenko.app.office.editor.TABLE_COMMANDS.size ->
                editor.run(com.usesenko.app.office.editor.TABLE_COMMANDS[id - MENU_TABLE].command)
            else -> return false
        }
        return true
    }

    private fun handleKey(event: KeyEvent): Boolean {
        if (composition.isActive) return false
        // The clipboard keys, as in a text field.
        if (event.isCtrlPressed && !event.isAltPressed) {
            // Ctrl+Shift+X is Strikethrough, not Cut.
            val id = when (event.keyCode) {
                KeyEvent.KEYCODE_C -> if (event.isShiftPressed) null else android.R.id.copy
                KeyEvent.KEYCODE_X -> if (event.isShiftPressed) null else android.R.id.cut
                KeyEvent.KEYCODE_V -> if (event.isShiftPressed) android.R.id.pasteAsPlainText else android.R.id.paste
                else -> null
            }
            if (id != null) return clipboardAction(id)
        }
        if (onShortcut(event)) return true
        val extend = event.isShiftPressed
        // Make Larger and Make Smaller: Ctrl+= (or +) and Ctrl+-.
        if (event.isCtrlPressed && (event.keyCode == KeyEvent.KEYCODE_EQUALS || event.keyCode == KeyEvent.KEYCODE_PLUS)) return scale(1.25f)
        if (event.isCtrlPressed && event.keyCode == KeyEvent.KEYCODE_MINUS) return scale(0.8f)
        // In a table, Tab and Shift+Tab go to the next and previous cell (SPEC.md "Table editing"); Ctrl+Tab is the platform's.
        if (event.keyCode == KeyEvent.KEYCODE_TAB && session.inTable && !event.isCtrlPressed && !event.isAltPressed) {
            session.perform(if (event.isShiftPressed) com.usesenko.app.office.core.OfficeCommand.PREVIOUS_CELL else com.usesenko.app.office.core.OfficeCommand.NEXT_CELL)
            return true
        }
        when (event.keyCode) {
            KeyEvent.KEYCODE_DEL -> session.backspace()
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> session.insert("\n")
            KeyEvent.KEYCODE_DPAD_LEFT -> session.move("caret.left", extend)
            KeyEvent.KEYCODE_DPAD_RIGHT -> session.move("caret.right", extend)
            KeyEvent.KEYCODE_DPAD_UP -> session.move("caret.up", extend)
            KeyEvent.KEYCODE_DPAD_DOWN -> session.move("caret.down", extend)
            else -> {
                val char = event.unicodeChar
                if (char == 0 || event.isCtrlPressed) return false
                session.insert(String(Character.toChars(char)))
            }
        }
        return true
    }

    /** The selection as offsets of the session's text index (start, end). */
    fun selectionOffsets(): Pair<Int, Int> {
        val a = session.textIndex.offset(session.anchor)
        val b = session.textIndex.offset(session.focus)
        return minOf(a, b) to maxOf(a, b)
    }

    companion object {
        /** The picture resize handle's radius (dp). */
        private const val HANDLE_RADIUS = 8f
        /** The handle's pointer target: 22 dp across, larger than it is drawn. */
        private const val HANDLE_HIT_RADIUS = 11f
        /** One wheel notch, in dp. */
        private const val WHEEL_STEP = 48f
        private const val MENU_UNDO = 0x5e01
        private const val MENU_REDO = 0x5e02
        private const val MENU_ALT_TEXT = 0x5e03
        private const val MENU_REPLACE = 0x5e04
        private const val MENU_DELETE_PICTURE = 0x5e05
        private const val MENU_TABLE = 0x5e10

        /** How much text around the selection the IME's extracted text holds. */
        private const val EXTRACT_WINDOW = 2_000

        /** The view's tag (tests find the canvas by it). */
        const val TAG = "docs.canvas"
        /** WordCraft's dark paper (`DARK_PAPER`, 0x33). */
        // style: exception (Document and canvas content: the page's paper in dark mode, as WordCraft draws it)
        val DARK_PAPER = Color.rgb(0x33, 0x33, 0x33)
    }
}
