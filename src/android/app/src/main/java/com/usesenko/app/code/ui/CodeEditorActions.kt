package com.usesenko.app.code.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.platform.TextToolbar
import com.usesenko.app.code.core.CodeCommand
import com.usesenko.app.code.core.CodeEditorCommand
import com.usesenko.app.code.core.CodeFailure

/** Cut, Copy, Paste and Select all for the editor (the system [TextToolbar] and the IME's context menu). */
internal class CodeEditorActions(private val state: CodeEditorState, private val context: Context, private val toolbar: TextToolbar?) {
    var onCommand: (CodeEditorCommand) -> Unit = {}
    var coordinates: () -> LayoutCoordinates? = { null }

    private val clipboard get() = context.getSystemService(ClipboardManager::class.java)

    /** A composition still open when the person taps elsewhere is committed, as a text field keeps it. */
    fun commitComposing() {
        val marked = state.composing ?: return
        state.setComposing(null, 0)
        if (!state.readOnly) onCommand(CodeCommand.Insert(marked))
        state.input?.restart()
    }

    /**
     * Copies the primary selection: cut lines whole, at most [MAX_COPY] UTF-16 units (the clipboard goes through a
     * binder transaction of about 1 MB), else nothing is copied and the workspace says it is too much. True when copied.
     */
    fun copy(): Boolean {
        val sel = state.selections.first()
        if (sel.isCaret) return false
        val text = state.copyText(sel.start, sel.end, MAX_COPY)
        if (text == null) { state.onRefused(CodeFailure.Limit); return false }
        val copied = runCatching { clipboard?.setPrimaryClip(ClipData.newPlainText(state.label, text)) }.isSuccess
        if (!copied) state.onRefused(CodeFailure.Limit)
        return copied
    }

    /** Cut: deletes only what was copied. */
    fun cut() {
        if (state.readOnly || state.selections.first().isCaret) return
        if (copy()) onCommand(CodeCommand.Named.DELETE_BACKWARD)
    }

    fun paste() {
        if (state.readOnly) return
        val text = clipboard?.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.coerceToText(context)?.toString()
        if (!text.isNullOrEmpty()) onCommand(CodeCommand.Insert(text))
    }

    fun selectAll() = state.selectAll()

    companion object {
        /** The largest copy, in UTF-16 units (about 800 KB, under the binder's 1 MB). */
        const val MAX_COPY = 400_000
    }

    fun showMenu() {
        val toolbar = toolbar ?: return
        val where = coordinates() ?: return
        val sel = state.selections.first()
        val line = sel.start.line
        val top = line * state.lineHeight - state.scrollY
        val left = state.textLeft + state.xOf(line, state.displayCol(sel.start)) - state.scrollX
        val right = state.textLeft + state.xOf(sel.end.line, state.displayCol(sel.end)) - state.scrollX
        val box = Rect(where.localToRoot(Offset(minOf(left, right), top)), where.localToRoot(Offset(maxOf(left, right) + 1f, top + state.lineHeight)))
        val ranged = !sel.isCaret
        toolbar.showMenu(
            rect = box,
            onCopyRequested = if (ranged) ({ copy(); toolbar.hide() }) else null,
            onPasteRequested = if (!state.readOnly) ({ paste(); toolbar.hide() }) else null,
            onCutRequested = if (ranged && !state.readOnly) ({ cut(); toolbar.hide() }) else null,
            onSelectAllRequested = { selectAll(); showMenu() },
        )
    }
}
