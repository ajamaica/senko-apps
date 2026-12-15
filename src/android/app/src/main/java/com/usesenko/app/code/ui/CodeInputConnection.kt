package com.usesenko.app.code.ui

import android.text.Editable
import android.text.InputType
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.ExtractedText
import android.view.inputmethod.ExtractedTextRequest
import android.view.inputmethod.InputMethodManager
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeEditorCommand
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import java.text.BreakIterator

/**
 * The IME's view of the editor. Composing text stays in [CodeEditorState.composing] (drawn, never sent) until the IME
 * commits it ([commitText], [finishComposingText]); only committed text reaches [onCommand], as one command, so a
 * composition is one undo step. The IME sees a bounded window of lines around the caret ([WINDOW_LINES] each way): its
 * offsets count UTF-16 units from the window's first line, the composition included, and every read
 * ([getTextBeforeCursor], [getTextAfterCursor], [getSelectedText], [getExtractedText]) and [deleteSurroundingText] stays
 * inside it; nothing here reads or keeps the whole file. When the caret leaves the window, it moves and the IME restarts.
 * A position never lands inside a surrogate pair. Read-only buffers take no text (`TYPE_NULL`). iOS twin: the
 * UITextInput part of Code/UI/CodeTextView.swift.
 */
internal class CodeInputConnection(
    private val target: View,
    private val state: CodeEditorState,
    private val onCommand: (CodeEditorCommand) -> Unit,
) : BaseInputConnection(target, true) {
    private val imm: InputMethodManager? = target.context.getSystemService(InputMethodManager::class.java)
    private val actions = CodeEditorActions(state, target.context, null).also { it.onCommand = onCommand }
    /** The window's first line. */
    private var origin = 0
    private var batch = 0
    private var pendingUpdate = false

    /** False once the IME let go of this connection (a restart made a new one). */
    var active = true

    private val windowLast: Int get() = minOf(state.lineCount - 1, origin + WINDOW_LINES * 2)

    /** Fills in what the IME is told about the editor when it connects. */
    fun configure(info: EditorInfo) {
        info.inputType = if (state.readOnly) InputType.TYPE_NULL
        else InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_MULTI_LINE or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
        info.imeOptions = EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_FLAG_NO_EXTRACT_UI or EditorInfo.IME_ACTION_NONE or
            EditorInfo.IME_FLAG_NO_ENTER_ACTION
        info.initialCapsMode = 0
        recenter()
        val (start, end) = selectionOffsets()
        info.initialSelStart = start
        info.initialSelEnd = end
    }

    // Telling the IME

    /** The editor's selection or text changed: report it, or restart when the caret left the window. */
    fun editorChanged() {
        if (!active) return
        if (batch > 0) { pendingUpdate = true; return }
        pendingUpdate = false
        if (recenter()) { restart(); return }
        val (start, end) = selectionOffsets()
        val marked = state.composing
        val composingStart = if (marked != null) offsetOf(state.composingAt) else -1
        val composingEnd = if (marked != null) composingStart + marked.length else -1
        imm?.updateSelection(target, start, end, composingStart, composingEnd)
    }

    /** The IME starts over with this editor (new text, a new window, read-only changed). */
    fun restart() {
        if (active) imm?.restartInput(target)
    }

    // Window and offsets

    private fun caretLine(): Int = if (state.composing != null) state.composingAt.line else state.selections.first().head.line

    /** Moves the window so it holds the caret; true when it moved. */
    private fun recenter(): Boolean {
        val line = caretLine()
        if (line in origin..windowLast) return false
        origin = maxOf(0, line - WINDOW_LINES)
        return true
    }

    private fun length(line: Int) = state.engineText(line).length

    /** The IME offset of an engine position (the composition counted after its start). */
    private fun offsetOf(pos: CodePos): Int {
        if (pos.line < origin) return 0
        val last = windowLast
        var offset = 0
        for (line in origin until minOf(pos.line, last)) offset += length(line) + 1
        // A position past the window counts as the window's end.
        offset += if (pos.line > last) length(last) else pos.col
        val marked = state.composing
        if (marked != null && pos > state.composingAt) offset += marked.length
        return offset
    }

    /** The engine position at an IME offset, kept inside the window and off surrogate pairs; inside the composition → its start. */
    private fun posAt(offset: Int): CodePos {
        var rest = offset
        val marked = state.composing
        if (marked != null) {
            val at = offsetOf(state.composingAt)
            if (rest > at) rest = if (rest < at + marked.length) at else rest - marked.length
        }
        if (rest <= 0) return CodePos(origin, 0)
        var line = origin
        while (true) {
            val len = length(line)
            if (rest <= len) return CodePos(line, snap(line, rest, forward = false))
            if (line >= windowLast) return CodePos(line, len)
            rest -= len + 1
            line += 1
        }
    }

    /** [col] on [line], moved off the middle of a surrogate pair. */
    private fun snap(line: Int, col: Int, forward: Boolean): Int {
        val text = state.engineText(line)
        if (col <= 0 || col >= text.length) return col.coerceIn(0, text.length)
        return if (Character.isLowSurrogate(text[col]) && Character.isHighSurrogate(text[col - 1])) (if (forward) col + 1 else col - 1) else col
    }

    /**
     * [pos] moved by [delta] UTF-16 units (a line break is one). It reads past the window when it has to (the text comes
     * from the engine anyway), so a delete at the window's first line still reaches the line above.
     */
    private fun step(pos: CodePos, delta: Int): CodePos {
        var line = pos.line
        var col = pos.col
        var rest = delta
        if (rest >= 0) {
            while (rest > 0) {
                val len = length(line)
                if (col + rest <= len) return CodePos(line, snap(line, col + rest, forward = true))
                if (line >= state.lineCount - 1) return CodePos(line, len)
                rest -= len - col + 1
                line += 1
                col = 0
            }
        } else {
            rest = -rest
            while (rest > 0) {
                if (col - rest >= 0) return CodePos(line, snap(line, col - rest, forward = false))
                if (line <= 0) return CodePos(line, 0)
                rest -= col + 1
                line -= 1
                col = length(line)
            }
        }
        return CodePos(line, col)
    }

    /** The IME's selection: the primary one, or the cursor inside the composition. */
    private fun selectionOffsets(): Pair<Int, Int> {
        if (state.composing != null) {
            val at = offsetOf(state.composingAt) + state.composingCursor
            return at to at
        }
        val sel = state.selections.first()
        return offsetOf(sel.anchor) to offsetOf(sel.head)
    }

    // Reading

    override fun getEditable(): Editable? = null

    override fun getTextBeforeCursor(n: Int, flags: Int): CharSequence {
        if (state.readOnly || n <= 0) return ""
        val limit = minOf(n, MAX_CONTEXT)
        val marked = state.composing
        val before = if (marked != null) textBefore(state.composingAt, limit) + marked.substring(0, state.composingCursor)
        else textBefore(state.selections.first().start, limit)
        return trimStart(before, limit)
    }

    override fun getTextAfterCursor(n: Int, flags: Int): CharSequence {
        if (state.readOnly || n <= 0) return ""
        val limit = minOf(n, MAX_CONTEXT)
        val marked = state.composing
        val after = if (marked != null) marked.substring(state.composingCursor) + textAfter(state.composingAt, limit)
        else textAfter(state.selections.first().end, limit)
        return trimEnd(after, limit)
    }

    override fun getSelectedText(flags: Int): CharSequence? {
        if (state.composing != null) return null
        val sel = state.selections.first()
        if (sel.isCaret) return null
        return state.text(sel.start, sel.end, limit = MAX_CONTEXT)
    }

    override fun getExtractedText(request: ExtractedTextRequest?, flags: Int): ExtractedText? {
        if (state.readOnly) return null
        recenter()
        val text = StringBuilder()
        for (line in origin..windowLast) {
            text.append(if (state.composing != null && line == state.composingAt.line) state.displayedText(line) else state.engineText(line))
            if (line != windowLast) text.append('\n')
            if (text.length > MAX_EXTRACTED) return null
        }
        val (start, end) = selectionOffsets()
        return ExtractedText().apply {
            this.text = text.toString()
            startOffset = 0
            partialStartOffset = -1
            partialEndOffset = -1
            selectionStart = start
            selectionEnd = end
            this.flags = 0
        }
    }

    override fun getCursorCapsMode(reqModes: Int): Int = 0

    private fun textBefore(pos: CodePos, limit: Int): String {
        val parts = ArrayDeque<String>()
        var total = 0
        var line = pos.line
        var col = pos.col
        while (true) {
            val text = state.engineText(line)
            val piece = text.substring(maxOf(0, minOf(col, text.length) - (limit - total)), minOf(col, text.length))
            parts.addFirst(piece)
            total += piece.length
            if (total >= limit || line <= origin || line == 0) break
            parts.addFirst("\n")
            total += 1
            line -= 1
            col = Int.MAX_VALUE
        }
        return parts.joinToString("")
    }

    private fun textAfter(pos: CodePos, limit: Int): String {
        val out = StringBuilder()
        var line = pos.line
        var col = pos.col
        while (true) {
            val text = state.engineText(line)
            val from = minOf(col, text.length)
            out.append(text, from, minOf(text.length, from + (limit - out.length)))
            if (out.length >= limit || line >= windowLast) break
            out.append('\n')
            line += 1
            col = 0
        }
        return out.toString()
    }

    private fun trimStart(text: String, limit: Int): String {
        var out = if (text.length > limit) text.substring(text.length - limit) else text
        if (out.isNotEmpty() && Character.isLowSurrogate(out[0])) out = out.substring(1)
        return out
    }

    private fun trimEnd(text: String, limit: Int): String {
        var out = if (text.length > limit) text.substring(0, limit) else text
        if (out.isNotEmpty() && Character.isHighSurrogate(out[out.length - 1])) out = out.substring(0, out.length - 1)
        return out
    }

    // Writing

    override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean {
        if (state.readOnly) return false
        val value = text?.toString().orEmpty()
        val cursor = if (newCursorPosition > 0) value.length + newCursorPosition - 1 else newCursorPosition
        state.setComposing(value, snapInside(value, cursor.coerceIn(0, value.length)))
        editorChanged()
        return true
    }

    /**
     * Refused: recomposing a word already in the engine would take it out of the engine while composed, and a composition
     * dropped (a tap, a tab switch) would lose it. `TYPE_TEXT_FLAG_NO_SUGGESTIONS` asks IMEs not to; device check owed.
     */
    override fun setComposingRegion(start: Int, end: Int): Boolean = false

    override fun finishComposingText(): Boolean {
        if (!active) return true
        val marked = state.composing ?: return true
        state.setComposing(null, 0)
        if (!state.readOnly) send(CodeCommand.Insert(marked))
        editorChanged()
        return true
    }

    override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
        state.setComposing(null, 0)
        if (state.readOnly) { editorChanged(); return false }
        val value = text?.toString().orEmpty()
        if (value.isNotEmpty()) send(if (value == "\n") CodeCommand.Named.NEW_LINE else CodeCommand.Insert(value))
        editorChanged()
        return true
    }

    /** One command whose answer the IME hears of once, from the caller's [editorChanged], not twice. */
    private fun send(command: CodeEditorCommand) {
        batch += 1
        try { onCommand(command) } finally { batch -= 1 }
        pendingUpdate = false
    }

    override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
        if (state.readOnly) return false
        if (state.composing != null) finishComposingText()
        val sel = state.selections.first()
        val from = step(sel.start, -maxOf(0, beforeLength))
        val to = step(sel.end, maxOf(0, afterLength))
        batch += 1
        try {
            if (sel.isCaret && afterLength <= 0 && from == graphemeBefore(sel.start)) {
                onCommand(CodeCommand.Named.DELETE_BACKWARD)
            } else if (sel.isCaret && beforeLength <= 0 && to == graphemeAfter(sel.end)) {
                onCommand(CodeCommand.Named.DELETE_FORWARD)
            } else {
                // The text after first, so the positions before it still hold; the selection itself is kept out.
                if (to > sel.end) deleteRange(sel.end, to)
                if (from < sel.start) deleteRange(from, sel.start)
            }
        } finally {
            batch -= 1
        }
        editorChanged()
        return true
    }

    /**
     * The same as [deleteSurroundingText], counted in code points: each side's count becomes the UTF-16 length of that
     * many code points before the selection's start and after its end.
     */
    override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean {
        if (state.readOnly) return false
        if (state.composing != null) finishComposingText()
        val sel = state.selections.first()
        val before = textBefore(sel.start, minOf(MAX_CONTEXT, maxOf(0, beforeLength) * 2))
        val after = textAfter(sel.end, minOf(MAX_CONTEXT, maxOf(0, afterLength) * 2))
        return deleteSurroundingText(unitsFromEnd(before, beforeLength), unitsFromStart(after, afterLength))
    }

    private fun unitsFromEnd(text: String, points: Int): Int {
        var at = text.length
        var left = points
        while (left > 0 && at > 0) { at = text.offsetByCodePoints(at, -1); left -= 1 }
        return text.length - at
    }

    private fun unitsFromStart(text: String, points: Int): Int {
        var at = 0
        var left = points
        while (left > 0 && at < text.length) { at = text.offsetByCodePoints(at, 1); left -= 1 }
        return at
    }

    private fun deleteRange(from: CodePos, to: CodePos) {
        state.selections = listOf(CodeSel(from, to))
        onCommand(CodeCommand.Named.DELETE_BACKWARD)
    }

    private fun graphemeBefore(pos: CodePos): CodePos {
        if (pos.col == 0) return if (pos.line == 0) pos else CodePos(pos.line - 1, length(pos.line - 1))
        val text = state.engineText(pos.line)
        val chars = BreakIterator.getCharacterInstance().apply { setText(text) }
        val col = minOf(pos.col, text.length)
        val before = chars.preceding(col)
        return CodePos(pos.line, if (before == BreakIterator.DONE) 0 else before)
    }

    private fun graphemeAfter(pos: CodePos): CodePos {
        val text = state.engineText(pos.line)
        if (pos.col >= text.length) return if (pos.line >= state.lineCount - 1) pos else CodePos(pos.line + 1, 0)
        val chars = BreakIterator.getCharacterInstance().apply { setText(text) }
        val after = chars.following(pos.col)
        return CodePos(pos.line, if (after == BreakIterator.DONE) text.length else after)
    }

    private fun snapInside(text: String, cursor: Int): Int =
        if (cursor in 1 until text.length && Character.isLowSurrogate(text[cursor]) && Character.isHighSurrogate(text[cursor - 1])) cursor - 1 else cursor

    override fun setSelection(start: Int, end: Int): Boolean {
        if (state.composing != null) finishComposingText()
        state.select(listOf(CodeSel(posAt(start), posAt(end))))
        return true
    }

    /**
     * A key the IME sends: typing keys are the editor's; anything else (arrows from a cursor swipe on the space bar)
     * goes on to the view as a key event, where the editor's caret keys take it.
     */
    override fun sendKeyEvent(event: KeyEvent): Boolean {
        if (state.composing != null && event.action == KeyEvent.ACTION_DOWN && isEditingKey(event)) finishComposingText()
        return codeTypingKey(event, state, onCommand) || super.sendKeyEvent(event)
    }

    override fun performContextMenuAction(id: Int): Boolean {
        when (id) {
            android.R.id.selectAll -> actions.selectAll()
            android.R.id.copy -> actions.copy()
            android.R.id.cut -> actions.cut()
            android.R.id.paste -> actions.paste()
            else -> return false
        }
        return true
    }

    override fun performEditorAction(editorAction: Int): Boolean = false

    override fun beginBatchEdit(): Boolean {
        batch += 1
        return true
    }

    override fun endBatchEdit(): Boolean {
        batch = maxOf(0, batch - 1)
        if (batch == 0 && pendingUpdate) editorChanged()
        return batch > 0
    }

    override fun requestCursorUpdates(cursorUpdateMode: Int): Boolean = false

    /** The IME let go: nothing is committed (a composition left open is dropped by the editor when it loses focus). */
    override fun closeConnection() {
        active = false
        batch = 0
        // BaseInputConnection calls finishComposingText; a closed connection must not commit the pending draft.
        super.closeConnection()
    }

    companion object {
        /** Lines the IME sees on each side of the caret. */
        const val WINDOW_LINES = 32
        /** At most this many UTF-16 units go to the IME in one read. */
        const val MAX_CONTEXT = 8_192
        const val MAX_EXTRACTED = 32_768
    }
}

private fun isEditingKey(event: KeyEvent): Boolean =
    event.keyCode == KeyEvent.KEYCODE_DEL || event.keyCode == KeyEvent.KEYCODE_FORWARD_DEL || event.keyCode == KeyEvent.KEYCODE_ENTER ||
        event.keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER || (event.getUnicodeChar(event.metaState) != 0 && !event.isCtrlPressed && !event.isMetaPressed)

/**
 * Typing keys, from the IME or a hardware keyboard: Backspace, Delete, Enter and printable characters, including those
 * a layout types with Alt (AltGr: `{ } [ ] \ | @ # ~` on many European layouts) and dead keys (`´` then `a` types `á`;
 * a dead key followed by a letter it can't accent types both). Ctrl and Meta are shortcuts; caret keys belong to the
 * keyboard handling ([CodeKeys]). True when the key was the editor's.
 */
internal fun codeTypingKey(event: KeyEvent, state: CodeEditorState, onCommand: (CodeEditorCommand) -> Unit): Boolean {
    val command: CodeEditorCommand = when (event.keyCode) {
        KeyEvent.KEYCODE_DEL -> CodeCommand.Named.DELETE_BACKWARD
        KeyEvent.KEYCODE_FORWARD_DEL -> CodeCommand.Named.DELETE_FORWARD
        KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> CodeCommand.Named.NEW_LINE
        else -> {
            if (event.isCtrlPressed || event.isMetaPressed) return false
            // Alt only types where the layout makes it a character (AltGr); else Alt+key is a shortcut.
            if (event.isAltPressed && !CodeKeys.altGrTypes(event)) return false
            val char = event.getUnicodeChar(event.metaState)
            if (char == 0) return false
            if (char and KeyCharacterMap.COMBINING_ACCENT != 0) {
                if (event.action == KeyEvent.ACTION_DOWN && !state.readOnly) state.deadKey = char and KeyCharacterMap.COMBINING_ACCENT_MASK
                return true
            }
            if (Character.isISOControl(char)) return false
            CodeCommand.Insert(codeDeadKeyText(state.takeDeadKey(), char))
        }
    }
    if (event.action == KeyEvent.ACTION_DOWN && !state.readOnly) {
        // A dead key followed by Backspace, Delete or Enter types the accent first, as a text field does.
        if (command !is CodeCommand.Insert) state.takeDeadKey().takeIf { it != 0 }?.let { onCommand(CodeCommand.Insert(String(Character.toChars(it)))) }
        onCommand(command)
    }
    return true
}

/** The text a dead key [accent] (0: none) and the character [char] type together. */
internal fun codeDeadKeyText(accent: Int, char: Int): String {
    if (accent == 0) return String(Character.toChars(char))
    val combined = KeyCharacterMap.getDeadChar(accent, char)
    if (combined != 0) return String(Character.toChars(combined))
    // A space types the accent alone; any other character it can't accent types both.
    return if (char == ' '.code) String(Character.toChars(accent)) else String(Character.toChars(accent)) + String(Character.toChars(char))
}
