package com.usesenko.app.code.ui

import androidx.compose.foundation.gestures.drag
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import com.usesenko.app.code.core.CodeFailure
import com.usesenko.app.code.core.CodeFindMatch
import com.usesenko.app.code.core.CodeLineCache
import com.usesenko.app.code.core.CodeLineChange
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeStyledLine
import com.usesenko.app.code.core.CodeSyntaxPalette
import java.text.BreakIterator
import kotlin.math.floor

/**
 * What [CodeEditor] shows and edits: the active buffer's [CodeLineCache], the engine's selections, the IME composition
 * and the scroll position. It holds no document: lines come from the cache, and committed input goes to `onCommand`,
 * which runs it in the engine and answers with [engineChanged]. Lines never wrap; line n sits at `n * lineHeight`.
 *
 * IME composing text lives here only ([composing], drawn over its line, underlined) until the IME commits it; losing
 * focus, a tab switch, a new cache or undo drops it, so it never reaches the engine or the disk. Positions are
 * `{line, col}`, col in UTF-16 units, as the engine and Android's InputConnection count. Main thread only. iOS twin:
 * Code/UI/CodeTextView.swift's state.
 */
@Stable
class CodeEditorState {
    /** The active buffer's lines; a new one drops the composition and redraws from the top ([bind]). */
    var cache: CodeLineCache?
        get() = cacheField
        set(value) = bind(value, readOnlyState)
    private var cacheField: CodeLineCache? = null

    /**
     * Shows [cache] (a tab switch, a reload, none): the composition is dropped, never sent, and the read-only state,
     * selections, label and first line are set in one step, so the IME starts over once.
     */
    fun bind(cache: CodeLineCache?, readOnly: Boolean, selections: List<CodeSel>? = null, label: String? = null, scrollLine: Int? = null) {
        if (composing != null) {
            composing = null
            composingCursor = 0
        }
        deadKey = 0
        cacheField = cache
        widest = 0f
        scrollX = 0f
        layouts.clear()
        readOnlyState = readOnly
        label?.let { this.label = it }
        selectionState = (selections ?: selectionState).ifEmpty { listOf(CodeSel.caret(CodePos(0, 0))) }
            .map { CodeSel(clamp(it.anchor), clamp(it.head)) }
        scrollY = scrollY.coerceIn(0f, maxScrollY())
        scrollLine?.let { scrollToLine(it) }
        textVersion += 1
        redraw()
        input?.restart()
    }

    private var selectionState by mutableStateOf(listOf(CodeSel.caret(CodePos(0, 0))))

    /** The engine's selections, the primary first. Set by the workspace; touch keeps one caret. */
    var selections: List<CodeSel>
        get() = selectionState
        set(value) {
            selectionState = value.ifEmpty { listOf(CodeSel.caret(CodePos(0, 0))) }
            redraw()
            input?.editorChanged()
        }

    private var readOnlyState by mutableStateOf(false)

    /** Read-only and binary buffers: no typing; moving and copying still work. */
    var readOnly: Boolean
        get() = readOnlyState
        set(value) {
            if (value == readOnlyState) return
            readOnlyState = value
            discardComposing()
            input?.restart()
        }

    /** The file's name, for TalkBack. */
    var label by mutableStateOf("")

    /** The pinch zoom ([CodeEditorFont]); NaN until [CodeEditor] reads the one saved on this device. */
    var fontZoom by mutableFloatStateOf(Float.NaN)
    /** The font size on screen now (dp), as [CodeEditor] last laid it out. */
    var fontSize = CodeEditorFont.BASE
        internal set

    /** The scope names spans index (the session's). */
    var scopes: () -> List<String> = { emptyList() }

    /** Selections the person made (a tap, the IME, a handle drag), for the workspace to keep in its tab. */
    var onSelectionChange: (List<CodeSel>) -> Unit = {}

    /** Something asked of the editor couldn't be done (a copy too large for the clipboard): the workspace says why. */
    var onRefused: (CodeFailure) -> Unit = {}

    /** Cut, Copy, Paste and Select all of the editor on screen (set by [CodeEditor]), for the hardware keyboard. */
    internal var actions: CodeEditorActions? = null

    /** A dead key typed on a hardware keyboard, waiting for the letter it accents (`KeyCharacterMap.getDeadChar`); 0: none. */
    internal var deadKey = 0

    /** The waiting dead key, cleared. */
    internal fun takeDeadKey(): Int = deadKey.also { deadKey = 0 }

    /** What follows a line cut short (localized; set by [CodeEditor]). */
    var longLineMarker: String = ""
        set(value) {
            if (value == field) return
            field = value
            layouts.clear()
            redraw()
        }

    var focused by mutableStateOf(false)
        internal set

    // Find

    /** In-file find's matches (engine positions, in order), drawn in ember under the text; [findCurrent] stronger. */
    var findMatches: List<CodeFindMatch> = emptyList()
        set(value) {
            field = value
            redraw()
        }
    var findCurrent: Int? = null
        set(value) {
            field = value
            redraw()
        }

    /** Lines Senko's waiting changes apply to (0-based): outlined in ember (CodePendingSuggestionBar holds the choice). */
    var pendingLines: List<IntRange> = emptyList()
        set(value) {
            if (field == value) return
            field = value
            redraw()
        }

    /**
     * The active file's diagnostics (a running server's), in text order: wavy underlines and gutter dots, drawn bounded
     * per frame ([CodeDiagnosticSpans]). [diagnosticReach] is their running maximum end line, kept with them.
     */
    var diagnosticMarks: List<CodeDiagnosticMark> = emptyList()
        set(value) {
            if (field == value) return
            field = value
            diagnosticReach = CodeDiagnosticSpans.reach(value)
            redraw()
        }
    internal var diagnosticReach: IntArray = IntArray(0)
        private set

    /** The font's advance when it is monospaced (every printable ASCII character as wide), else 0; kept per style. */
    private var advanceKey: TextStyle? = null
    private var advanceValue = 0f

    internal fun monospaceAdvance(): Float {
        val measurer = measurer ?: return 0f
        if (advanceKey == style) return advanceValue
        val narrow = measurer.measure("iiiiiiiiii", style, softWrap = false, maxLines = 1).getHorizontalPosition(10, true)
        val wide = measurer.measure("WWWWWWWWWW", style, softWrap = false, maxLines = 1).getHorizontalPosition(10, true)
        advanceValue = if (kotlin.math.abs(narrow - wide) < 0.01f) wide / 10f else 0f
        advanceKey = style
        return advanceValue
    }

    /** The underline's wave, kept while the line height and width stay (CodeEditorDraw). */
    private var waveKey = 0f to 0f
    private var waveShape: androidx.compose.ui.graphics.Path? = null

    internal fun wave(lineHeight: Float, width: Float, make: (Float) -> androidx.compose.ui.graphics.Path): androidx.compose.ui.graphics.Path {
        val key = lineHeight to width
        waveShape?.takeIf { waveKey == key }?.let { return it }
        return make(width).also { waveShape = it; waveKey = key }
    }

    /**
     * A key a completion list, the signature banner or the Info card takes before the editor (Tab, ↑, ↓, Esc, with no
     * modifier): true when it was theirs. Return goes through the editor's own command (the workspace's gate).
     */
    var onPopupKey: (Int) -> Boolean = { false }

    /** A pointer resting on the text ([CodePos]) or moving on (null): the Info card for a pointer. */
    var onPointerRest: (CodePos?, Boolean) -> Unit = { _, _ -> }

    /** The editor takes the keyboard when it next shows (Edit on a card, from another tab). */
    var focusWhenShown = false

    /** Where [match] is highlighted on its first line, from the text's left edge: the tests' check of UTF-16 columns. */
    fun findHighlightBox(match: CodeFindMatch): Pair<Float, Float> {
        val end = if (match.end.line == match.start.line) displayCol(match.end) else displayedText(match.start.line).length
        return xOf(match.start.line, displayCol(match.start)) to xOf(match.start.line, end)
    }

    /** Selects [match] and scrolls it into view (find's ↑ / ↓). */
    fun showFindMatch(match: CodeFindMatch) {
        discardComposing()
        select(listOf(CodeSel(match.start, match.end)))
        scrollCaretIntoView()
    }

    // Composition

    /** IME composing text, drawn at [composingAt] and never sent to the engine. */
    var composing: String? by mutableStateOf(null)
        private set
    var composingAt = CodePos(0, 0)
        private set
    /** The IME's cursor inside [composing], in UTF-16 units. */
    var composingCursor = 0
        private set

    // Geometry (pixels; set by CodeEditor)

    var scrollX by mutableFloatStateOf(0f)
        internal set
    var scrollY by mutableFloatStateOf(0f)
        internal set
    internal var lineHeight = 0f
    internal var charWidth = 0f
    internal var textLeft = 0f
    /** A lane before the line numbers (px): the lightbulb's, while a server serves the tab (Phase 5); 0 otherwise. */
    var gutterLead by mutableFloatStateOf(0f)
    internal var viewport by mutableStateOf(IntSize.Zero)
    /** The widest line drawn so far (horizontal scroll range). */
    internal var widest = 0f
    private var pendingScrollLine: Int? = null

    /** Bumped on every change that needs a redraw. */
    var version by mutableIntStateOf(0)
        private set
    /** Bumped when the text shown changed (an edit, a new buffer). */
    internal var textVersion by mutableIntStateOf(0)
        private set
    /** Bumped by edits only (highlights of later lines are fetched again a moment later); a new buffer is not one. */
    internal var editVersion by mutableIntStateOf(0)
        private set

    /** The IME connection now serving this editor, and the node that can show the keyboard. */
    internal var input: CodeInputConnection? = null
    internal var showKeyboard: () -> Unit = {}
    /** Gives the editor the keys (find closing); set by [CodeEditor]. */
    internal var requestFocus: () -> Unit = {}

    // Lines as drawn

    internal class LineLayout(val source: CodeStyledLine?, val composing: String?, val composingCol: Int, val layout: TextLayoutResult)

    internal val layouts = HashMap<Int, LineLayout>()
    internal var measurer: TextMeasurer? = null
    internal var style: TextStyle = TextStyle.Default
    internal var palette: CodeSyntaxPalette? = null
    internal var dark = false
    /** The theme's primary (ember) for the find matches and Senko's waiting changes, set by the editor (CodeEditorDraw). */
    internal var ember: androidx.compose.ui.graphics.Color = androidx.compose.ui.graphics.Color.Unspecified
    /** Where each selection handle is drawn (primary selection only), for dragging. */
    internal var handles: List<Offset> = emptyList()

    val lineCount: Int get() = cache?.lineCount ?: 1

    /** The engine's text of [line] (no line break), "" when it isn't there. */
    fun engineText(line: Int): String = cache?.line(line)?.text ?: ""

    /** The text drawn for [line]: the engine's, cut short past [MAX_DRAWN_COLUMNS], with the composition spliced in. */
    fun displayedText(line: Int): String {
        val text = drawn(line)
        val marked = composing ?: return text
        if (composingAt.line != line) return text
        val col = composingAt.col.coerceIn(0, text.length)
        return text.substring(0, col) + marked + text.substring(col)
    }

    /** Whether [line] is drawn cut short (the engine cut it at [MAX_DRAWN_COLUMNS]). */
    fun isCut(line: Int): Boolean = cache?.line(line)?.isCut ?: false

    /** [line]'s length in all (UTF-16), the part past a cut included. */
    fun fullLength(line: Int): Int = cache?.line(line)?.let { it.length ?: it.text.length } ?: 0

    /** [line] as drawn without the composition: the engine's text, with the marker after a cut line. */
    internal fun drawn(line: Int): String {
        val styled = cache?.line(line) ?: return ""
        return if (styled.isCut) styled.text + longLineMarker else styled.text
    }

    /** The first line on screen (kept with the tab). */
    val firstVisibleLine: Int
        get() = if (lineHeight > 0) (scrollY / lineHeight).toInt().coerceIn(0, lineCount - 1) else pendingScrollLine ?: 0

    /** The lines on screen (at least the first). */
    val visibleLines: IntRange
        get() {
            val first = firstVisibleLine
            if (lineHeight <= 0 || viewport.height <= 0) return first..first
            val last = floor((scrollY + viewport.height) / lineHeight).toInt()
            return first..minOf(lineCount - 1, maxOf(first, last))
        }

    /** Scrolls so that [line] is the first visible one. */
    fun scrollToLine(line: Int) {
        if (lineHeight <= 0) { pendingScrollLine = line; return }
        pendingScrollLine = null
        scrollY = (line * lineHeight).coerceIn(0f, maxScrollY())
    }

    // Changes

    /** The engine's answer to a command: its selections, and the lines it changed (the cache already moved them). */
    fun engineChanged(selections: List<CodeSel>, changed: CodeLineChange?) {
        if (changed != null) {
            shiftLayouts(changed)
            textVersion += 1
            editVersion += 1
        }
        selectionState = selections.ifEmpty { listOf(CodeSel.caret(CodePos(0, 0))) }
        scrollCaretIntoView()
        redraw()
        input?.editorChanged()
    }

    /** The whole text may have changed (undo, redo, a reload): forget the drawn lines and tell the IME. */
    fun documentChanged() {
        layouts.clear()
        selectionState = selectionState.map { CodeSel(clamp(it.anchor), clamp(it.head)) }
        scrollY = scrollY.coerceIn(0f, maxScrollY())
        textVersion += 1
        editVersion += 1
        redraw()
        input?.restart()
    }

    /** Drops the composition without sending it anywhere, and tells the IME to start over. */
    fun discardComposing() {
        if (composing == null) return
        composing = null
        composingCursor = 0
        layouts.remove(composingAt.line)
        redraw()
        input?.restart()
    }

    /** The composition, as the IME set it; null or "" ends it without a commit. */
    internal fun setComposing(text: String?, cursor: Int) {
        val previous = composingAt.line
        if (text.isNullOrEmpty()) {
            composing = null
            composingCursor = 0
        } else {
            if (composing == null) composingAt = selectionState.first().start
            composing = text
            composingCursor = cursor.coerceIn(0, text.length)
        }
        layouts.remove(previous)
        layouts.remove(composingAt.line)
        redraw()
    }

    /** Selections the person made: kept here, told to the workspace and the IME. */
    internal fun select(selections: List<CodeSel>) {
        this.selections = selections
        onSelectionChange(selectionState)
    }

    /** Selects the word around [pos] (or the character there when it isn't in a word). */
    internal fun selectWord(pos: CodePos) {
        val text = engineText(pos.line)
        if (text.isEmpty()) { select(listOf(CodeSel.caret(pos))); return }
        val words = BreakIterator.getWordInstance().apply { setText(text) }
        val at = pos.col.coerceIn(0, text.length)
        val end = words.following(minOf(at, text.length - 1)).let { if (it == BreakIterator.DONE) text.length else it }
        val start = words.preceding(end).let { if (it == BreakIterator.DONE) 0 else it }
        select(listOf(CodeSel(CodePos(pos.line, start), CodePos(pos.line, end))))
    }

    /**
     * Selects the whole buffer here (the engine refuses commands on read-only buffers, so this never asks it), to the
     * end of the last line even when it is drawn cut.
     */
    internal fun selectAll() {
        val last = lineCount - 1
        select(listOf(CodeSel(CodePos(0, 0), CodePos(last, fullLength(last)))))
    }

    /**
     * The text between two positions for a copy: cut lines read whole, or null when it is longer than [limit] UTF-16
     * units (it stops reading there).
     */
    fun copyText(from: CodePos, to: CodePos, limit: Int): String? {
        val start = minOf(from, to)
        val end = maxOf(from, to)
        val cache = cache ?: return ""
        val out = StringBuilder()
        for (line in start.line..end.line) {
            // The line's whole length is known before it is read whole: a copy past the limit stops here.
            if (out.length + minOf(fullLength(line), if (line == end.line) end.col else Int.MAX_VALUE) -
                (if (line == start.line) start.col else 0) > limit) return null
            val text = cache.wholeText(line)
            val a = if (line == start.line) start.col.coerceIn(0, text.length) else 0
            val b = if (line == end.line) end.col.coerceIn(a, text.length) else text.length
            if (out.length + (b - a) > limit) return null
            out.append(text, a, b)
            if (line != end.line) out.append('\n')
            if (out.length > limit) return null
        }
        return out.toString()
    }

    /** The text between two positions, or null when it is longer than [limit] UTF-16 units. */
    fun text(from: CodePos, to: CodePos, limit: Int = Int.MAX_VALUE): String? {
        val start = minOf(from, to)
        val end = maxOf(from, to)
        val out = StringBuilder()
        for (line in start.line..end.line) {
            val text = engineText(line)
            val a = if (line == start.line) start.col.coerceIn(0, text.length) else 0
            val b = if (line == end.line) end.col.coerceIn(a, text.length) else text.length
            out.append(text, a, b)
            if (line != end.line) out.append('\n')
            if (out.length > limit) return null
        }
        return out.toString()
    }

    private fun clamp(pos: CodePos): CodePos {
        val line = pos.line.coerceIn(0, lineCount - 1)
        return CodePos(line, pos.col.coerceIn(0, engineText(line).length))
    }

    internal fun redraw() {
        version += 1
    }

    /** Keeps the laid-out lines of [lines] plus a page each way (the line cache's focus window) and forgets the rest. */
    internal fun trimLayouts(lines: IntRange) {
        val page = cache?.page ?: LAYOUT_PAGE
        val keep = (lines.first - page)..(lines.last + page)
        layouts.keys.retainAll { it in keep }
    }

    private fun shiftLayouts(change: CodeLineChange) {
        val removedEnd = change.first + change.removed
        val delta = change.inserted - change.removed
        val moved = HashMap<Int, LineLayout>()
        for ((line, layout) in layouts) {
            if (line < change.first) moved[line] = layout
            else if (line >= removedEnd) moved[line + delta] = layout
        }
        layouts.clear()
        layouts.putAll(moved)
    }

    // Layout

    /** The drawn column of an engine position (the composition on its line pushes later columns along). */
    internal fun displayCol(pos: CodePos): Int {
        val col = minOf(pos.col, drawn(pos.line).length)
        val marked = composing ?: return col
        return if (composingAt.line == pos.line && pos.col > composingAt.col) col + marked.length else col
    }

    /** The engine column of a drawn one on [line] (a column inside the composition is its start). */
    internal fun engineCol(line: Int, displayCol: Int): Int {
        val engine = engineText(line)
        val drawnLength = minOf(engine.length, MAX_DRAWN_COLUMNS)
        val marked = composing
        var col = displayCol
        if (marked != null && composingAt.line == line && col > composingAt.col) {
            col = if (col < composingAt.col + marked.length) composingAt.col else col - marked.length
        }
        col = col.coerceIn(0, drawnLength)
        // Never inside a surrogate pair.
        if (col in 1 until engine.length && Character.isLowSurrogate(engine[col]) && Character.isHighSurrogate(engine[col - 1])) col -= 1
        return col
    }

    /** [line] laid out with its highlights (kept while its engine line and composition stay the same). */
    internal fun layout(line: Int): TextLayoutResult? {
        val measurer = measurer ?: return null
        val source = cache?.line(line)
        val marked = composing?.takeIf { composingAt.line == line }
        layouts[line]?.let { kept ->
            if (kept.source === source && kept.composing == marked && kept.composingCol == composingAt.col) return kept.layout
        }
        val result = measurer.measure(annotated(line, source, marked), style, softWrap = false, maxLines = 1,
            constraints = Constraints())
        layouts[line] = LineLayout(source, marked, composingAt.col, result)
        widest = maxOf(widest, result.size.width.toFloat())
        return result
    }

    private fun annotated(line: Int, source: CodeStyledLine?, marked: String?): AnnotatedString {
        val text = displayedText(line)
        val palette = palette
        val builder = AnnotatedString.Builder(text)
        if (palette != null) builder.addStyle(SpanStyle(color = palette.text.of(dark)), 0, text.length)
        val names = scopes()
        val drawnEngine = minOf(source?.text?.length ?: 0, MAX_DRAWN_COLUMNS)
        // A line cut at MAX_DRAWN_COLUMNS is drawn plain: thousands of styled runs on one line cost seconds to lay out.
        if (palette != null && source != null && !source.isCut) {
            for (span in source.spans) {
                val name = names.getOrNull(span.scope) ?: continue
                var start = span.start.coerceIn(0, drawnEngine)
                var end = span.end.coerceIn(start, drawnEngine)
                if (marked != null) {
                    if (start >= composingAt.col) start += marked.length
                    if (end > composingAt.col) end += marked.length
                }
                if (end > start) builder.addStyle(SpanStyle(color = palette.color(name).of(dark)), start, minOf(end, text.length))
            }
        }
        if (marked != null) {
            val at = composingAt.col.coerceIn(0, text.length - marked.length)
            builder.addStyle(SpanStyle(textDecoration = TextDecoration.Underline), at, at + marked.length)
        }
        return builder.toAnnotatedString()
    }

    /** The x of a drawn column on [line], from the text's left edge. */
    internal fun xOf(line: Int, displayCol: Int): Float {
        val layout = layout(line) ?: return displayCol * charWidth
        return layout.getHorizontalPosition(displayCol.coerceIn(0, layout.layoutInput.text.length), usePrimaryDirection = true)
    }

    /** The engine position under a point in the editor's own coordinates. */
    internal fun positionAt(point: Offset): CodePos {
        if (lineHeight <= 0) return CodePos(0, 0)
        val line = floor((point.y + scrollY) / lineHeight).toInt().coerceIn(0, lineCount - 1)
        val layout = layout(line) ?: return CodePos(line, 0)
        val x = point.x - textLeft + scrollX
        val display = layout.getOffsetForPosition(Offset(x, layout.size.height / 2f))
        return CodePos(line, engineCol(line, display))
    }

    internal fun maxScrollY(): Float = maxOf(0f, lineCount * lineHeight + lineHeight * 2 - viewport.height)

    internal fun maxScrollX(): Float = maxOf(0f, textLeft + widest + charWidth * 4 - viewport.width)

    /** Scrolls by [dy] pixels (clamped); the distance actually moved. */
    internal fun scrollByY(dy: Float): Float {
        val old = scrollY
        scrollY = (old + dy).coerceIn(0f, maxScrollY())
        pendingScrollLine = null
        return scrollY - old
    }

    internal fun scrollByX(dx: Float): Float {
        val old = scrollX
        scrollX = (old + dx).coerceIn(0f, maxScrollX())
        return scrollX - old
    }

    /** Scrolls so the primary caret is on screen (after an edit, and after a caret key). */
    internal fun scrollCaretIntoView() {
        if (lineHeight <= 0 || viewport.height <= 0) return
        val head = selectionState.first().head
        val top = head.line * lineHeight
        if (top < scrollY) scrollY = top
        else if (top + lineHeight > scrollY + viewport.height) scrollY = (top + lineHeight - viewport.height).coerceIn(0f, maxScrollY())
        val x = xOf(head.line, displayCol(head))
        val visibleWidth = viewport.width - textLeft
        if (visibleWidth <= 0) return
        if (x < scrollX) scrollX = maxOf(0f, x - charWidth * 4)
        else if (x > scrollX + visibleWidth - charWidth * 2) scrollX = (x - visibleWidth + charWidth * 4).coerceIn(0f, maxOf(0f, maxScrollX()))
    }

    /** Fetches the visible lines again after an edit (a comment opened above changes later highlights). */
    internal fun refreshVisibleStyles() {
        val cache = cache ?: return
        if (cache.refresh(visibleLines)) redraw()
    }

    /** Visible text, for tests (each line as drawn). */
    internal fun visibleText(): String = visibleLines.joinToString("\n") { displayedText(it) }

    /** The caret's line as drawn (the composition included): what TalkBack reads as the editor's text. */
    fun currentLineText(): String = displayedText(selectionState.first().head.line.coerceIn(0, lineCount - 1))

    /**
     * TalkBack's Previous line and Next line: the caret to the start of that line, which is then read. A composition is
     * dropped first, never sent. False at either end.
     */
    fun moveLine(forward: Boolean): Boolean {
        val target = selectionState.first().head.line + if (forward) 1 else -1
        if (target !in 0 until lineCount) return false
        discardComposing()
        select(listOf(CodeSel.caret(CodePos(target, 0))))
        scrollCaretIntoView()
        return true
    }

    companion object {
        /** How much of a very long line is drawn, in UTF-16 units (only lines over the engine's 64 KiB, read-only). */
        const val MAX_DRAWN_COLUMNS = 10_000
        private const val LAYOUT_PAGE = 200
    }
}
