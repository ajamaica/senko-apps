package com.usesenko.app.ui.terminal.canvas

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Typeface
import android.view.ActionMode
import android.view.GestureDetector
import android.view.HapticFeedbackConstants
import android.view.Menu
import android.view.MenuItem
import android.view.MotionEvent
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.viewinterop.AndroidView
import com.usesenko.app.ui.direction.KeepLtr
import com.usesenko.app.ui.terminal.emulator.CursorShape
import com.usesenko.app.ui.terminal.emulator.TerminalEmulator
import com.usesenko.app.ui.terminal.emulator.TerminalFrame
import com.usesenko.app.ui.terminal.emulator.TerminalNative
import com.usesenko.app.ui.terminal.emulator.TerminalPalette
import com.usesenko.app.ui.terminal.emulator.TextAttributes
import com.usesenko.app.ui.terminal.rememberJetBrainsMonoTypeface
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

@Composable
fun TerminalNativeViewCompose(
    emulator: TerminalEmulator,
    modifier: Modifier,
    onResize: (cols: Int, rows: Int) -> Unit,
    onTap: () -> Unit,
) {
    val face = rememberJetBrainsMonoTypeface()
    // A terminal is a left-to-right grid in every app language: the island sets the hosted View's direction too.
    KeepLtr {
        AndroidView(
            factory = { context ->
                TerminalNativeView(context, face).apply {
                    layoutDirection = View.LAYOUT_DIRECTION_LTR
                    textDirection = View.TEXT_DIRECTION_LTR
                }
            },
            modifier = modifier,
            // The terminal tells the view when it changes (TerminalEmulator.onChange): output composes nothing again.
            update = { view -> view.attachEmulator(emulator, onResize, onTap) },
        )
    }
}

/**
 * Draws a terminal's lines. Each frame reads the lines on show from the core once, packed ([TerminalFrame]), and draws a
 * line as runs: one rectangle for each stretch of one background and one text call for each stretch of one style.
 */
class TerminalNativeView(
    context: Context,
    private val typeface: Typeface,
) : View(context) {
    private var emulator: TerminalEmulator? = null
    private var resized: (Int, Int) -> Unit = { _, _ -> }
    private var tapped: () -> Unit = {}
    private val frame = TerminalFrame()
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        // A run of characters is drawn as the cells it fills: no pair of them is joined or moved.
        fontFeatureSettings = "'liga' 0, 'clig' 0, 'calt' 0, 'kern' 0"
    }
    private val boldTypeface = Typeface.create(typeface, Typeface.BOLD)
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private var columnWidth = 1f
    private var lineHeight = 1f
    private var baseline = 1f
    /** The colour and the style bits [ink] is set to. */
    private var inkColour = 0
    private var inkStyle = -1
    /** The characters of the run being put together, and a character past the first plane as its two halves. */
    private var line = CharArray(0)
    private val pair = CharArray(2)
    /**
     * Whether a character is one column wide as this font draws it, plain and bold, by [slot]: those can be drawn in one
     * call with their neighbours and land on their cells.
     */
    private val joins = arrayOf(BooleanArray(SLOTS), BooleanArray(SLOTS))
    private var cursorOn = true
    /** The selection's two corners, as column and row of the lines on show. */
    private var selection: IntArray? = null
    private var selectionMode: ActionMode? = null
    /** The part of a line a drag has moved that has not scrolled yet. */
    private var dragged = 0f
    private val changed: () -> Unit = { postInvalidateOnAnimation() }
    private val blink = object : Runnable {
        override fun run() {
            if (!isAttachedToWindow) return
            cursorOn = !cursorOn
            invalidate()
            postDelayed(this, 500)
        }
    }
    private val gestures = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(event: MotionEvent): Boolean { dragged = 0f; return true }
        override fun onSingleTapConfirmed(event: MotionEvent): Boolean {
            if (selection != null) {
                selectionMode?.finish()
                selection = null
            } else {
                tapped()
            }
            invalidate()
            return true
        }
        override fun onLongPress(event: MotionEvent) { selectWord(event.x, event.y) }
        override fun onScroll(first: MotionEvent?, current: MotionEvent, distanceX: Float, distanceY: Float): Boolean {
            val terminal = emulator ?: return false
            dragged -= distanceY / lineHeight
            val lines = dragged.toInt()
            dragged -= lines
            terminal.scrollOffset += lines
            return true
        }
    })
    init {
        isFocusable = true
        setFontMetrics()
    }
    private fun setFontMetrics() {
        ink.textSize = FONT_SP * resources.displayMetrics.scaledDensity
        style(0)
        columnWidth = ink.measureText("M").coerceAtLeast(1f)
        val metrics = ink.fontMetrics
        lineHeight = (metrics.bottom - metrics.top).coerceAtLeast(1f)
        baseline = -metrics.top
        val sample = CharArray(SLOTS) { scalar(it).toChar() }
        val widths = FloatArray(SLOTS)
        for (weight in 0..1) {
            style(if (weight == 1) TextAttributes.BOLD else 0)
            ink.getTextWidths(sample, 0, SLOTS, widths)
            for (index in 0 until SLOTS) joins[weight][index] = abs(widths[index] - columnWidth) < 0.01f
        }
    }
    /** Sets [ink] to the style bits of a cell's attributes. */
    private fun style(style: Int) {
        if (style == inkStyle) return
        val bold = style and TextAttributes.BOLD != 0
        ink.typeface = if (bold) boldTypeface else typeface
        ink.isFakeBoldText = bold
        ink.textSkewX = if (style and TextAttributes.ITALIC != 0) -0.25f else 0f
        ink.isUnderlineText = style and TextAttributes.UNDERLINE != 0
        ink.isStrikeThruText = style and TextAttributes.STRIKETHROUGH != 0
        inkStyle = style
    }
    private fun pen(colour: Int, style: Int) {
        if (colour != inkColour) { ink.color = colour; inkColour = colour }
        style(style)
    }
    fun attachEmulator(emulator: TerminalEmulator, onResize: (Int, Int) -> Unit, onTap: () -> Unit) {
        resized = onResize
        tapped = onTap
        if (emulator === this.emulator) return
        this.emulator?.onChange = null
        this.emulator = emulator
        if (isAttachedToWindow) emulator.onChange = changed
        invalidate()
    }
    /** Tells the owner how many columns and lines the view holds. */
    private fun fit() {
        if (width > 0 && height > 0) resized(max(1, (width / columnWidth).toInt()), max(1, (height / lineHeight).toInt()))
    }
    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        emulator?.onChange = changed
        cursorOn = true
        removeCallbacks(blink)
        postDelayed(blink, 500)
        invalidate()
    }
    override fun onDetachedFromWindow() {
        emulator?.onChange = null
        removeCallbacks(blink)
        selectionMode?.finish()
        super.onDetachedFromWindow()
    }
    /** The person's text size can change under a view that stays: the grid is measured again. */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        setFontMetrics()
        fit()
        invalidate()
    }
    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        fit()
    }
    override fun onTouchEvent(event: MotionEvent): Boolean {
        gestures.onTouchEvent(event)
        return true
    }

    private fun selectWord(x: Float, y: Float) {
        val terminal = emulator ?: return
        terminal.read(frame)
        if (frame.rows == 0 || frame.cols == 0) return
        val row = (y / lineHeight).toInt().coerceIn(0, frame.rows - 1)
        val last = frame.cols - 1
        val column = (x / columnWidth).toInt().coerceIn(0, last)
        fun word(index: Int): Boolean {
            val code = frame.scalar(row, index)
            return Character.isLetterOrDigit(code) || (code in 1..127 && code.toChar() in "_-/.:~?&=%+#@")
        }
        var left = column
        var right = column
        if (word(column)) {
            while (left > 0 && word(left - 1)) left--
            while (right < last && word(right + 1)) right++
        }
        selectionMode?.finish()
        selection = intArrayOf(left, row, right, row)
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
        selectionMode = startActionMode(selectionActions, ActionMode.TYPE_FLOATING)
        invalidate()
    }
    private val selectionActions = object : ActionMode.Callback2() {
        override fun onCreateActionMode(mode: ActionMode, menu: Menu): Boolean {
            menu.add(0, 1, 0, android.R.string.copy).setShowAsAction(MenuItem.SHOW_AS_ACTION_ALWAYS)
            menu.add(0, 2, 1, android.R.string.selectAll).setShowAsAction(MenuItem.SHOW_AS_ACTION_ALWAYS)
            return true
        }
        override fun onPrepareActionMode(mode: ActionMode, menu: Menu): Boolean = false
        override fun onActionItemClicked(mode: ActionMode, item: MenuItem): Boolean {
            val terminal = emulator ?: return false
            return when (item.itemId) {
                1 -> {
                    selection?.let { bounds ->
                        val text = terminal.getSelectedText(bounds[0], bounds[1], bounds[2], bounds[3])
                        context.getSystemService(ClipboardManager::class.java)
                            .setPrimaryClip(ClipData.newPlainText("Terminal", text))
                    }
                    mode.finish()
                    true
                }
                2 -> {
                    selection = intArrayOf(0, 0, terminal.cols - 1, terminal.rows - 1)
                    invalidate()
                    true
                }
                else -> false
            }
        }
        override fun onDestroyActionMode(mode: ActionMode) {
            selection = null
            selectionMode = null
            invalidate()
        }
        override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
            val bounds = selection
            if (bounds == null) outRect.set(0, 0, width, lineHeight.toInt())
            else outRect.set(
                (min(bounds[0], bounds[2]) * columnWidth).toInt(),
                (min(bounds[1], bounds[3]) * lineHeight).toInt(),
                ((max(bounds[0], bounds[2]) + 1) * columnWidth).toInt(),
                ((max(bounds[1], bounds[3]) + 1) * lineHeight).toInt(),
            )
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        fill.color = TerminalPalette.defaultBackgroundArgb
        canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), fill)
        val terminal = emulator ?: return
        terminal.read(frame)
        if (line.size < frame.cols) line = CharArray(frame.cols)
        for (row in 0 until frame.rows) {
            drawBackgrounds(canvas, row)
            drawText(canvas, row)
        }
        selection?.let { bounds ->
            fill.color = 0x663399ff
            val forward = bounds[1] < bounds[3] || (bounds[1] == bounds[3] && bounds[0] <= bounds[2])
            val firstColumn = bounds[if (forward) 0 else 2]
            val firstRow = bounds[if (forward) 1 else 3]
            val lastColumn = bounds[if (forward) 2 else 0]
            val lastRow = bounds[if (forward) 3 else 1]
            for (row in max(0, firstRow)..min(frame.rows - 1, lastRow)) {
                val left = (if (row == firstRow) firstColumn else 0).coerceAtLeast(0)
                val right = if (row == lastRow) lastColumn else frame.cols - 1
                if (left <= right) canvas.drawRect(left * columnWidth, row * lineHeight, (right + 1) * columnWidth, (row + 1) * lineHeight, fill)
            }
        }
        val row = frame.cursorRow
        val column = frame.cursorCol
        if (frame.cursorVisible && cursorOn && row in 0 until frame.rows && column in 0 until frame.cols) {
            val x = column * columnWidth
            val y = row * lineHeight
            fill.color = TerminalPalette.defaultForegroundArgb
            when (frame.cursorShape) {
                CursorShape.BLOCK -> {
                    canvas.drawRect(x, y, x + columnWidth, y + lineHeight, fill)
                    val scalar = frame.scalar(row, column)
                    if (scalar != 0) drawOne(canvas, scalar, x, y, TerminalPalette.defaultBackgroundArgb, 0)
                }
                CursorShape.UNDERLINE -> canvas.drawRect(x, y + lineHeight - 2f, x + columnWidth, y + lineHeight, fill)
                CursorShape.BAR -> canvas.drawRect(x, y, x + 2f, y + lineHeight, fill)
            }
        }
    }

    /** One rectangle for each stretch of cells of one background that is not the terminal's own. */
    private fun drawBackgrounds(canvas: Canvas, row: Int) {
        val cells = frame.cells
        val cols = frame.cols
        val base = frame.index(row, 0)
        val plain = TerminalPalette.defaultBackgroundArgb
        val top = row * lineHeight
        var start = 0
        var colour = plain
        for (col in 0 until cols) {
            val at = base + col * TerminalNative.CELL_INTS
            // The right half of a wide character is its left half's colour.
            val here = if (cells[at] and TerminalNative.TRAILER != 0) colour
                else if (cells[at + 3] and TextAttributes.INVERSE == 0) TerminalPalette.argb(cells[at + 2], false)
                else TerminalPalette.argb(cells[at + 1], true)
            if (here != colour) {
                if (colour != plain) { fill.color = colour; canvas.drawRect(start * columnWidth, top, col * columnWidth, top + lineHeight, fill) }
                start = col
                colour = here
            }
        }
        if (colour != plain) { fill.color = colour; canvas.drawRect(start * columnWidth, top, cols * columnWidth, top + lineHeight, fill) }
    }

    /**
     * One text call for each stretch of one-column characters of one colour and style; any other character (a wide one,
     * one this font draws at another width) on its own cell.
     */
    private fun drawText(canvas: Canvas, row: Int) {
        val cells = frame.cells
        val base = frame.index(row, 0)
        val top = row * lineHeight
        val lined = TextAttributes.UNDERLINE or TextAttributes.STRIKETHROUGH
        var open = false
        var start = 0
        var length = 0
        // The run as far as its last character that shows: the blanks a line ends with are not drawn.
        var inked = 0
        var runColour = 0
        var runStyle = 0
        for (col in 0 until frame.cols) {
            val at = base + col * TerminalNative.CELL_INTS
            val head = cells[at]
            val attributes = cells[at + 3]
            var scalar = head and TerminalNative.SCALAR
            if (head and TerminalNative.TRAILER != 0 || attributes and TextAttributes.HIDDEN != 0 || (scalar == 0 && attributes and lined == 0)) {
                // Nothing shows here. A blank rides in a run that has no line under or through it, as a space.
                if (open) {
                    if (head and TerminalNative.TRAILER == 0 && runStyle and lined == 0) line[length++] = ' '
                    else { drawRun(canvas, start, inked, top, runColour, runStyle); open = false }
                }
                continue
            }
            val bold = attributes and TextAttributes.BOLD != 0
            val inverse = attributes and TextAttributes.INVERSE != 0
            val opaque = if (inverse) TerminalPalette.argb(cells[at + 2], false) else TerminalPalette.argb(cells[at + 1], true, bold)
            val colour = if (attributes and TextAttributes.DIM != 0) (opaque and 0xffffff) or (128 shl 24) else opaque
            val style = attributes and STYLE
            // A blank with a line under or through it is a space that shows.
            if (scalar == 0) scalar = ' '.code
            val slot = slot(scalar)
            if (slot >= 0 && joins[if (bold) 1 else 0][slot]) {
                if (open && (colour != runColour || style != runStyle)) { drawRun(canvas, start, inked, top, runColour, runStyle); open = false }
                if (!open) { open = true; start = col; length = 0; runColour = colour; runStyle = style }
                line[length++] = scalar.toChar()
                inked = length
            } else {
                if (open) { drawRun(canvas, start, inked, top, runColour, runStyle); open = false }
                drawOne(canvas, scalar, col * columnWidth, top, colour, style)
            }
        }
        if (open) drawRun(canvas, start, inked, top, runColour, runStyle)
    }

    private fun drawRun(canvas: Canvas, start: Int, count: Int, top: Float, colour: Int, style: Int) {
        pen(colour, style)
        canvas.drawTextRun(line, 0, count, 0, count, start * columnWidth, top + baseline, false, ink)
    }

    private fun drawOne(canvas: Canvas, scalar: Int, x: Float, top: Float, colour: Int, style: Int) {
        pen(colour, style)
        canvas.drawText(pair, 0, Character.toChars(scalar, pair, 0), x, top + baseline, ink)
    }

    private companion object {
        const val FONT_SP = 13f
        /** The attributes that change how a character is inked. */
        const val STYLE = TextAttributes.BOLD or TextAttributes.ITALIC or TextAttributes.UNDERLINE or TextAttributes.STRIKETHROUGH
        /**
         * The characters that can be drawn in a run: ASCII, Latin-1, box drawing and block elements. None of them is shaped
         * by its neighbours or changes the direction of a line.
         */
        const val ASCII = 0x7F - 0x20
        const val LATIN = 0x100 - 0xA0
        const val BOXES = 0x25A0 - 0x2500
        const val SLOTS = ASCII + LATIN + BOXES
        /** Where [scalar] is in a [joins] table; -1 for a character that is always drawn on its own. */
        fun slot(scalar: Int): Int = when (scalar) {
            in 0x20 until 0x7F -> scalar - 0x20
            in 0xA0 until 0x100 -> scalar - 0xA0 + ASCII
            in 0x2500 until 0x25A0 -> scalar - 0x2500 + ASCII + LATIN
            else -> -1
        }
        /** The character a [joins] slot stands for. */
        fun scalar(slot: Int): Int = when {
            slot < ASCII -> slot + 0x20
            slot < ASCII + LATIN -> slot - ASCII + 0xA0
            else -> slot - ASCII - LATIN + 0x2500
        }
    }
}
