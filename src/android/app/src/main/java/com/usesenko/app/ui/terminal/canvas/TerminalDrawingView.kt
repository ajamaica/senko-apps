package com.usesenko.app.ui.terminal.canvas

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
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
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.viewinterop.AndroidView
import com.usesenko.app.ui.terminal.emulator.CursorShape
import com.usesenko.app.ui.terminal.emulator.TerminalCell
import com.usesenko.app.ui.terminal.emulator.TerminalEmulator
import com.usesenko.app.ui.terminal.emulator.TerminalPalette
import com.usesenko.app.ui.terminal.emulator.TextAttributes
import com.usesenko.app.ui.terminal.rememberJetBrainsMonoTypeface
import kotlin.math.max
import kotlin.math.min
import com.usesenko.app.ui.direction.KeepLtr

@Composable
fun TerminalNativeViewCompose(
    emulator: TerminalEmulator,
    modifier: Modifier,
    onResize: (cols: Int, rows: Int) -> Unit,
    onTap: () -> Unit,
) {
    val face = rememberJetBrainsMonoTypeface()
    // Reading the state here makes public terminal mutations invalidate the Android view.
    emulator.version.value
    emulator.selectionRect.value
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
            update = { view ->
                view.attachEmulator(emulator, onResize, onTap)
                view.setFontSizeSp(13f)
                view.invalidate()
            },
        )
    }
}

class TerminalNativeView(
    context: Context,
    private val typeface: Typeface,
) : View(context) {
    private var terminal: TerminalEmulator? = null
    private var resized: (Int, Int) -> Unit = { _, _ -> }
    private var tapped: () -> Unit = {}
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply { this.typeface = this@TerminalNativeView.typeface }
    private val boldTypeface = Typeface.create(typeface, Typeface.BOLD)
    private val fill = Paint(Paint.ANTI_ALIAS_FLAG)
    private var columnWidth = 1f
    private var lineHeight = 1f
    private var baseline = 1f
    private var fontSp = 13f
    private var cursorOn = true
    private var selectionMode: ActionMode? = null
    private val blink = object : Runnable {
        override fun run() {
            if (!isAttachedToWindow) return
            cursorOn = !cursorOn
            invalidate()
            postDelayed(this, 500)
        }
    }
    private val gestures = GestureDetector(context, object : GestureDetector.SimpleOnGestureListener() {
        override fun onDown(event: MotionEvent): Boolean = true
        override fun onSingleTapConfirmed(event: MotionEvent): Boolean {
            if (terminal?.selectionRect?.value != null) {
                selectionMode?.finish()
                terminal?.clearSelectionRect()
            } else {
                tapped()
            }
            invalidate()
            return true
        }
        override fun onLongPress(event: MotionEvent) { selectWord(event.x, event.y) }
        override fun onScroll(first: MotionEvent?, current: MotionEvent, distanceX: Float, distanceY: Float): Boolean {
            val emulator = terminal ?: return false
            emulator.scrollOffset += (-distanceY / lineHeight).toInt()
            invalidate()
            return true
        }
    })
    init {
        isFocusable = true
        setFontMetrics()
    }
    private fun setFontMetrics() {
        ink.typeface = typeface
        ink.isFakeBoldText = false
        ink.textSkewX = 0f
        ink.textSize = fontSp * resources.displayMetrics.scaledDensity
        columnWidth = ink.measureText("M").coerceAtLeast(1f)
        val metrics = ink.fontMetrics
        lineHeight = (metrics.bottom - metrics.top).coerceAtLeast(1f)
        baseline = -metrics.top
    }
    fun attachEmulator(emulator: TerminalEmulator, onResize: (Int, Int) -> Unit, onTap: () -> Unit) {
        terminal = emulator
        resized = onResize
        tapped = onTap
        invalidate()
    }
    fun setFontSizeSp(sp: Float) {
        fontSp = sp
        setFontMetrics()
        invalidate()
    }
    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        cursorOn = true
        removeCallbacks(blink)
        postDelayed(blink, 500)
    }
    override fun onDetachedFromWindow() {
        removeCallbacks(blink)
        selectionMode?.finish()
        super.onDetachedFromWindow()
    }
    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (w > 0 && h > 0) resized(max(1, (w / columnWidth).toInt()), max(1, (h / lineHeight).toInt()))
    }
    override fun onTouchEvent(event: MotionEvent): Boolean {
        gestures.onTouchEvent(event)
        return true
    }

    private fun selectWord(x: Float, y: Float) {
        val emulator = terminal ?: return
        val row = (y / lineHeight).toInt().coerceIn(0, emulator.rows - 1)
        val cells = emulator.visibleLines().getOrNull(row) ?: return
        val column = (x / columnWidth).toInt().coerceIn(0, cells.lastIndex)
        fun word(index: Int): Boolean {
            val code = cells[index].char
            return Character.isLetterOrDigit(code) || (code in 0..127 && code.toChar() in "_-/.:~?&=%+#@")
        }
        var left = column
        var right = column
        if (word(column)) {
            while (left > 0 && word(left - 1)) left--
            while (right < cells.lastIndex && word(right + 1)) right++
        }
        selectionMode?.finish()
        emulator.setSelectionRect(left, row, right, row)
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
            val emulator = terminal ?: return false
            return when (item.itemId) {
                1 -> {
                    emulator.selectionRect.value?.let { bounds ->
                        val text = emulator.getSelectedText(bounds[0], bounds[1], bounds[2], bounds[3])
                        context.getSystemService(ClipboardManager::class.java)
                            .setPrimaryClip(ClipData.newPlainText("Terminal", text))
                    }
                    mode.finish()
                    true
                }
                2 -> {
                    emulator.setSelectionRect(0, 0, emulator.cols - 1, emulator.rows - 1)
                    invalidate()
                    true
                }
                else -> false
            }
        }
        override fun onDestroyActionMode(mode: ActionMode) {
            terminal?.clearSelectionRect()
            selectionMode = null
            invalidate()
        }
        override fun onGetContentRect(mode: ActionMode, view: View, outRect: Rect) {
            val bounds = terminal?.selectionRect?.value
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
        fill.color = TerminalPalette.defaultBackground.toArgb()
        canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), fill)
        val emulator = terminal ?: return
        val lines = emulator.visibleLines()
        lines.forEachIndexed { row, cells ->
            cells.forEachIndexed { column, cell ->
                if (!cell.isWideTrailer) drawCell(canvas, cell, column * columnWidth, row * lineHeight)
            }
        }
        emulator.selectionRect.value?.let { selection ->
            fill.color = 0x663399ff
            val forward = selection[1] < selection[3] || (selection[1] == selection[3] && selection[0] <= selection[2])
            val firstColumn = selection[if (forward) 0 else 2]
            val firstRow = selection[if (forward) 1 else 3]
            val lastColumn = selection[if (forward) 2 else 0]
            val lastRow = selection[if (forward) 3 else 1]
            for (row in max(0, firstRow)..min(emulator.rows - 1, lastRow)) {
                val left = (if (row == firstRow) firstColumn else 0).coerceAtLeast(0)
                val right = if (row == lastRow) lastColumn else emulator.cols - 1
                if (left <= right) canvas.drawRect(left * columnWidth, row * lineHeight, (right + 1) * columnWidth, (row + 1) * lineHeight, fill)
            }
        }
        if (emulator.cursorVisible && cursorOn && emulator.scrollOffset == 0) {
            val (column, row) = emulator.cursorPos()
            val x = column * columnWidth
            val y = row * lineHeight
            fill.color = TerminalPalette.defaultForeground.toArgb()
            when (emulator.cursorShape) {
                CursorShape.BLOCK -> {
                    canvas.drawRect(x, y, x + columnWidth, y + lineHeight, fill)
                    lines.getOrNull(row)?.getOrNull(column)?.let { cell ->
                        if (cell.char != 0 && !cell.isWideTrailer) {
                            ink.typeface = typeface
                            ink.color = TerminalPalette.defaultBackground.toArgb()
                            ink.alpha = 255
                            ink.isFakeBoldText = false
                            ink.textSkewX = 0f
                            ink.isUnderlineText = false
                            ink.isStrikeThruText = false
                            canvas.drawText(String(Character.toChars(cell.char)), x, y + baseline, ink)
                        }
                    }
                }
                CursorShape.UNDERLINE -> canvas.drawRect(x, y + lineHeight - 2f, x + columnWidth, y + lineHeight, fill)
                CursorShape.BAR -> canvas.drawRect(x, y, x + 2f, y + lineHeight, fill)
            }
        }
    }
    private fun drawCell(canvas: Canvas, cell: TerminalCell, x: Float, y: Float) {
        val flags = cell.attributes
        val inverse = flags.has(TextAttributes.INVERSE)
        val bold = flags.has(TextAttributes.BOLD)
        val foreground = if (inverse) cell.background else cell.foreground
        val background = if (inverse) cell.foreground else cell.background
        fill.color = TerminalPalette.resolve(background, false).toArgb()
        if (fill.color != TerminalPalette.defaultBackground.toArgb())
            canvas.drawRect(x, y, x + columnWidth * cell.width, y + lineHeight, fill)
        if (flags.has(TextAttributes.HIDDEN) || cell.char == 0) return
        if (cell.char == 32 && !flags.has(TextAttributes.UNDERLINE) && !flags.has(TextAttributes.STRIKETHROUGH)) return
        ink.color = TerminalPalette.resolve(foreground, true, bold).toArgb()
        ink.alpha = if (flags.has(TextAttributes.DIM)) 128 else 255
        ink.typeface = if (bold) boldTypeface else typeface
        ink.isFakeBoldText = bold
        ink.textSkewX = if (flags.has(TextAttributes.ITALIC)) -0.25f else 0f
        ink.isUnderlineText = flags.has(TextAttributes.UNDERLINE)
        ink.isStrikeThruText = flags.has(TextAttributes.STRIKETHROUGH)
        canvas.drawText(String(Character.toChars(cell.char)), x, y + baseline, ink)
    }
}
