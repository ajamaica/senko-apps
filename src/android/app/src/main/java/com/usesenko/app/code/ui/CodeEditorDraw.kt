package com.usesenko.app.code.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText

internal fun DrawScope.drawEditor(state: CodeEditorState, numbers: TextMeasurer, gutterStyle: TextStyle, gutterPad: Float, gap: Float,
                                 caretWidth: Float, handleRadius: Float) {
    val palette = state.palette ?: return
    val dark = state.dark
    val lh = state.lineHeight
    // Reads that redraw: the version, the scroll position, the composition and focus.
    state.version
    val scrollX = state.scrollX
    val scrollY = state.scrollY
    state.composing
    val focused = state.focused
    drawRect(palette.background.of(dark))
    if (lh <= 0f) return
    val lines = state.visibleLines
    // The first frame reads only what it draws; the pages around it come after (the style pump).
    state.cache?.ensure(lines)
    val digits = state.lineCount.toString().length
    // The lightbulb's lane (while a server serves the tab) comes first; the numbers keep their own place after it.
    val lead = state.gutterLead
    val gutterWidth = lead + digits * numbers.measure("0", gutterStyle).size.width + gutterPad * 2
    val left = gutterWidth + gap
    state.textLeft = left
    val primary = state.selections.first()

    // The current line.
    if (primary.head.line in lines) {
        drawRect(palette.currentLine.of(dark), Offset(0f, primary.head.line * lh - scrollY), Size(size.width, lh))
    }
    // Selections.
    state.selections.forEachIndexed { index, sel ->
        if (sel.isCaret) return@forEachIndexed
        val color = if (index == 0) palette.selection.of(dark) else palette.secondarySelection.of(dark)
        for (line in maxOf(lines.first, sel.start.line)..minOf(lines.last, sel.end.line)) {
            val x0 = if (line == sel.start.line) state.xOf(line, state.displayCol(sel.start)) else 0f
            val x1 = if (line == sel.end.line) state.xOf(line, state.displayCol(sel.end))
            else state.xOf(line, state.displayedText(line).length) + state.charWidth
            drawRect(color, Offset(left + x0 - scrollX, line * lh - scrollY), Size(maxOf(0f, x1 - x0), lh))
        }
    }
    drawFindMatches(state, lines, left, scrollX, scrollY, dark)
    drawPendingOutline(state, lines, left, scrollY, dark)
    // Text.
    for (line in lines) {
        val layout = state.layout(line) ?: continue
        val top = line * lh - scrollY + (lh - layout.size.height) / 2f
        drawText(layout, topLeft = Offset(left - scrollX, top))
    }
    // Diagnostics: wavy underlines under the merged spans of the visible lines (bounded per frame).
    val frame = drawDiagnostics(state, lines, left, scrollX, scrollY, dark, palette.gutter.of(dark))
    // Carets: the primary one while focused, secondary ones always.
    val caretColor = palette.caret.of(dark)
    state.selections.forEachIndexed { index, sel ->
        if (index == 0 && !focused) return@forEachIndexed
        if (sel.head.line !in lines) return@forEachIndexed
        val col = if (index == 0 && state.composing != null) state.composingAt.col + state.composingCursor else state.displayCol(sel.head)
        val x = left + state.xOf(sel.head.line, col) - scrollX
        drawRect(if (index == 0) caretColor else caretColor.copy(alpha = .7f), Offset(x - caretWidth / 2, sel.head.line * lh - scrollY),
            Size(caretWidth, lh))
    }
    // The primary selection's handles.
    state.handles = if (!primary.isCaret && focused) {
        listOf(primary.start, primary.end).map { pos ->
            Offset(left + state.xOf(pos.line, state.displayCol(pos)) - scrollX, (pos.line + 1) * lh - scrollY + handleRadius)
        }.onEach { drawCircle(caretColor, handleRadius, it) }
    } else emptyList()
    // The gutter stays put while the text scrolls sideways.
    drawRect(palette.background.of(dark), Offset.Zero, Size(gutterWidth, size.height))
    for (line in lines) {
        val number = numbers.measure((line + 1).toString(), gutterStyle.copy(
            color = if (line == primary.head.line) palette.text.of(dark) else palette.gutter.of(dark)))
        drawText(number, topLeft = Offset(gutterWidth - gutterPad - number.size.width, line * lh - scrollY + (lh - number.size.height) / 2f))
    }
    // A dot per line with a diagnostic, in its worst severity's colour.
    if (frame != null) {
        val radius = minOf(gutterPad * 0.32f, lh * 0.15f)
        for ((line, severity) in frame.dots) {
            drawCircle(severity.color(dark, palette.gutter.of(dark)), radius, Offset(lead + gutterPad * 0.5f, line * lh - scrollY + lh / 2f))
        }
    }
    // Layouts (and the lines they hold) stay only near the screen, as the line cache does.
    state.trimLayouts(lines)
}

/**
 * The active file's diagnostics on the visible lines: each mark found by the interval lookup and clamped to the screen,
 * the covered columns merged per line and (severity, stale) ([CodeDiagnosticSpans]), only the merged ends measured, and
 * one path stroked per colour: wavy for errors, warnings and info, dotted for hints, half strength when stale. The work
 * is bounded by the visible lines whatever the server sent. The frame's gutter dots are returned for the gutter.
 */
private fun DrawScope.drawDiagnostics(state: CodeEditorState, lines: IntRange, left: Float, scrollX: Float, scrollY: Float, dark: Boolean,
                                      hint: Color): CodeDiagnosticSpans.Frame? {
    val marks = state.diagnosticMarks
    if (marks.isEmpty()) return null
    val frame = CodeDiagnosticSpans.frame(marks, state.diagnosticReach, lines) { minOf(state.engineText(it).length, CodeEditorState.MAX_DRAWN_COLUMNS) }
    if (frame.spans.isEmpty()) return frame
    val lh = state.lineHeight
    val step = lh * 0.16f
    val amplitude = lh * 0.06f
    val width = maxOf(1f, lh / 18f)
    // One wave as wide as the screen, made once per line height and width: each merged span stamps it (clipped to the
    // span, shifted to its line) in one draw call, so a frame's cost is the number of spans, never their length.
    val wave = state.wave(lh, size.width + step * 4) {
        Path().apply {
            var x = 0f
            var up = true
            moveTo(0f, 0f)
            while (x < it) {
                x += step
                lineTo(x, if (up) -amplitude else amplitude)
                up = !up
            }
        }
    }
    val hintEffect = PathEffect.dashPathEffect(floatArrayOf(width * 1.5f, width * 2f))
    val short = HashMap<Color, Path>()
    // Only merged ends are measured, and a line's start and end need no measuring (0 and its laid-out width): a whole
    // line, the common case of a long diagnostic, costs nothing to place.
    // On a monospaced font, a line of printable ASCII places a column at col × the advance: no measuring at all.
    val advance = state.monospaceAdvance()
    val ascii = HashMap<Int, Boolean>()
    fun x(line: Int, col: Int): Float {
        if (col <= 0 && (state.composing == null || state.composingAt.line != line)) return 0f
        val display = state.displayCol(com.usesenko.app.code.core.CodePos(line, col))
        if (advance > 0f && ascii.getOrPut(line) { state.displayedText(line).all { it in ' '..'~' } }) return display * advance
        val layout = state.layout(line) ?: return display * state.charWidth
        if (display >= layout.layoutInput.text.length) return layout.size.width.toFloat()
        return state.xOf(line, display)
    }
    for (span in frame.spans) {
        val x0 = left - scrollX + x(span.line, span.start)
        val x1 = if (span.end > span.start) left - scrollX + x(span.line, span.end) else x0 + maxOf(state.charWidth, 4f)
        if (x1 < 0f || x0 > size.width) continue
        val from = maxOf(x0, left)
        val to = minOf(x1, size.width)
        if (to <= from) continue
        val y = (span.line + 1) * lh - scrollY - amplitude - width
        val color = span.severity.color(dark, hint).let { if (span.stale) it.copy(alpha = it.alpha * 0.5f) else it }
        if (span.severity == com.usesenko.app.code.core.CodeDiagnostic.Severity.HINT) {
            drawLine(color, Offset(from, y), Offset(to, y), strokeWidth = width, pathEffect = hintEffect)
        } else if (to - from < size.width / 4) {
            // A short span: its own few segments, into one path per colour, stroked once below (many short spans from a
            // hostile server cost their total width, never a screen-wide stroke each).
            val path = short.getOrPut(color) { Path() }
            var x = from - ((from - left) % (step * 2))
            var up = true
            path.moveTo(from, y)
            while (x < to) {
                x += step
                path.lineTo(minOf(x, to), if (up) y - amplitude else y + amplitude)
                up = !up
            }
        } else {
            // A long span stamps the screen-wide wave, clipped. The wave keeps its phase, so neighbouring spans join up.
            val phase = from - ((from - left) % (step * 2))
            clipRect(from, y - amplitude - width, to, y + amplitude + width) {
                translate(phase, y) { drawPath(wave, color, style = Stroke(width = width)) }
            }
        }
    }
    for ((color, path) in short) drawPath(path, color, style = Stroke(width = width))
    return frame
}

/** Senko's waiting changes: an ember outline around the lines each applies to (iOS drawPendingOutline). */
private fun DrawScope.drawPendingOutline(state: CodeEditorState, lines: IntRange, left: Float, scrollY: Float, dark: Boolean) {
    val pending = state.pendingLines
    if (pending.isEmpty()) return
    val ember = state.ember
    val lh = state.lineHeight
    val radius = CornerRadius(lh * 0.2f)
    for (range in pending) {
        if (range.last < lines.first || range.first > lines.last) continue
        val topLeft = Offset(left - lh * 0.3f, range.first * lh - scrollY + 1f)
        val size = Size(size.width - topLeft.x - 2f, (range.last - range.first + 1) * lh - 2f)
        drawRoundRect(ember.copy(alpha = if (dark) .08f else .06f), topLeft, size, radius)
        drawRoundRect(ember.copy(alpha = if (dark) .75f else .7f), topLeft, size, radius, style = Stroke(width = 1.5f * lh / 21f))
    }
}

/** The find matches on the visible lines: a soft ember fill with a ring, the current one fuller. */
private fun DrawScope.drawFindMatches(state: CodeEditorState, lines: IntRange, left: Float, scrollX: Float, scrollY: Float, dark: Boolean) {
    val matches = state.findMatches
    if (matches.isEmpty()) return
    val ember = state.ember
    val lh = state.lineHeight
    val inset = lh * 0.1f
    val radius = CornerRadius(lh * 0.15f)
    // The first match on screen, by binary search (there can be 10 000).
    var low = 0
    var high = matches.size
    while (low < high) {
        val mid = (low + high) / 2
        if (matches[mid].end.line < lines.first) low = mid + 1 else high = mid
    }
    for (index in low until matches.size) {
        val match = matches[index]
        if (match.start.line > lines.last) break
        val current = index == state.findCurrent
        for (line in maxOf(lines.first, match.start.line)..minOf(lines.last, match.end.line)) {
            val x0 = if (line == match.start.line) state.xOf(line, state.displayCol(match.start)) else 0f
            val x1 = if (line == match.end.line) state.xOf(line, state.displayCol(match.end))
            else state.xOf(line, state.displayedText(line).length) + state.charWidth
            val topLeft = Offset(left + x0 - scrollX, line * lh - scrollY + inset)
            val size = Size(maxOf(0f, x1 - x0), lh - inset * 2)
            drawRoundRect(ember.copy(alpha = if (current) (if (dark) .34f else .32f) else (if (dark) .16f else .14f)), topLeft, size, radius)
            drawRoundRect(ember.copy(alpha = if (dark) .6f else .55f), topLeft, size, radius,
                style = Stroke(width = if (current) 1.5f * lh / 21f else lh / 21f))
        }
    }
}
