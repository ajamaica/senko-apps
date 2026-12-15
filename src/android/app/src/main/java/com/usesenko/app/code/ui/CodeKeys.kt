package com.usesenko.app.code.ui

import android.content.Context
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import androidx.annotation.StringRes
import androidx.compose.ui.geometry.Offset
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeShortcutTable
import com.usesenko.app.code.core.CodeShortcuts
import java.text.BreakIterator

/**
 * Senko Code's hardware keyboard: a key event matched against [CodeShortcutTable] and run through [CodeCommands], so a
 * shortcut does what its bar key or palette row does (the `OfficeKeys` pattern). The workspace screen routes every key
 * its focused children leave unhandled here; plain arrows move the editor's caret while it has focus. Meta is the
 * system's. A shortcut is consumed even when it can't run now (a later phase, a read-only tab), so nothing else acts on
 * it, and a held key repeats only for commands that repeat ([CodeShortcuts.repeats]). Shortcuts are listed in the system's
 * keyboard shortcuts helper ([helperGroups]). iOS twin: Code/UI/CodeKeyCommands.swift.
 */
internal object CodeKeys {
    private const val PLATFORM = "android"

    /** The key as the table names it: up, down, left, right, f12, else its base character on the layout, lowercased. */
    fun key(event: KeyEvent): String? = when (event.keyCode) {
        KeyEvent.KEYCODE_DPAD_UP -> "up"
        KeyEvent.KEYCODE_DPAD_DOWN -> "down"
        KeyEvent.KEYCODE_DPAD_LEFT -> "left"
        KeyEvent.KEYCODE_DPAD_RIGHT -> "right"
        KeyEvent.KEYCODE_F12 -> "f12"
        KeyEvent.KEYCODE_F2 -> "f2"
        KeyEvent.KEYCODE_MOVE_HOME -> "home"
        KeyEvent.KEYCODE_MOVE_END -> "end"
        else -> {
            val map = runCatching { event.keyCharacterMap }.getOrNull() ?: KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD)
            val character = map.get(event.keyCode, 0) and KeyCharacterMap.COMBINING_ACCENT_MASK
            if (character == 0 || Character.isISOControl(character)) null else String(Character.toChars(character)).lowercase()
        }
    }

    /** Whether Alt (with Shift if held, without Ctrl) makes [event]'s key type a character other than its own. */
    fun altGrTypes(event: KeyEvent): Boolean {
        val map = runCatching { event.keyCharacterMap }.getOrNull() ?: return false
        val shift = event.metaState and KeyEvent.META_SHIFT_MASK
        val base = map.get(event.keyCode, shift)
        val withAlt = map.get(event.keyCode, shift or (event.metaState and KeyEvent.META_ALT_MASK))
        return altGrTypes(base, withAlt)
    }

    /** A printable [withAlt] that differs from [base]: the layout types a character with Alt (AltGr). */
    fun altGrTypes(base: Int, withAlt: Int): Boolean {
        val char = withAlt and KeyCharacterMap.COMBINING_ACCENT_MASK
        return char != 0 && char != base && !Character.isISOControl(char)
    }

    /** Ctrl is Primary; Shift and Alt are themselves. */
    fun modifiers(event: KeyEvent): Set<CodeShortcuts.Modifier> = buildSet {
        if (event.isCtrlPressed) add(CodeShortcuts.Modifier.PRIMARY)
        if (event.isShiftPressed) add(CodeShortcuts.Modifier.SHIFT)
        if (event.isAltPressed) add(CodeShortcuts.Modifier.ALT)
    }

    /**
     * True when [event] was a Code key (handled, refused or a held repeat); false for anything else. Escape closes find
     * (or Search). A key that Alt turns into a character on the layout (AltGr: Ctrl+Alt+F on some layouts types a
     * letter) is left to type it, never taken as a shortcut.
     */
    fun handle(event: KeyEvent, commands: CodeCommands): Boolean {
        if (event.action != KeyEvent.ACTION_DOWN || event.isMetaPressed || event.isFunctionPressed) return false
        if (event.keyCode == KeyEvent.KEYCODE_ESCAPE && event.modifiers == 0) return commands.escape()
        if (event.isAltPressed && altGrTypes(event)) return false
        val key = key(event) ?: return false
        val modifiers = modifiers(event)
        val command = commands.table.match(key, modifiers, PLATFORM) ?: caretKey(key, modifiers, commands)
            ?: return editingKey(key, modifiers, commands)
        if (event.repeatCount > 0 && !CodeShortcuts.repeats(command)) return true
        commands.run(command)
        return true
    }

    /**
     * The editor's own keys while it has focus: Ctrl+C, X, V and A (the clipboard and Select all, as its menu), Shift
     * with an arrow (the selection grows from its anchor), and Home and End (the line's start and end, Shift too).
     */
    private fun editingKey(key: String, modifiers: Set<CodeShortcuts.Modifier>, commands: CodeCommands): Boolean {
        val editor = commands.model.editor
        if (!editor.focused) return false
        val shift = modifiers == setOf(CodeShortcuts.Modifier.SHIFT)
        if (modifiers == setOf(CodeShortcuts.Modifier.PRIMARY)) {
            val actions = editor.actions ?: return false
            when (key) {
                "c" -> actions.copy()
                "x" -> { editor.discardComposing(); actions.cut() }
                "v" -> { editor.discardComposing(); actions.paste() }
                "a" -> { editor.discardComposing(); actions.selectAll() }
                else -> return false
            }
            return true
        }
        if (modifiers.isNotEmpty() && !shift) return false
        val move = when (key) {
            "left" -> CodeCaretMove.LEFT
            "right" -> CodeCaretMove.RIGHT
            "up" -> CodeCaretMove.UP
            "down" -> CodeCaretMove.DOWN
            "home" -> CodeCaretMove.LINE_START
            "end" -> CodeCaretMove.LINE_END
            else -> return false
        }
        editor.discardComposing()
        moveCaret(editor, move, extend = shift)
        return true
    }

    /** A plain arrow while the editor has focus moves its caret. */
    private fun caretKey(key: String, modifiers: Set<CodeShortcuts.Modifier>, commands: CodeCommands): CodeCommandID? {
        if (modifiers.isNotEmpty() || !commands.model.editor.focused) return null
        return when (key) {
            "left" -> CodeCommandID.CARET_LEFT
            "right" -> CodeCommandID.CARET_RIGHT
            "up" -> CodeCommandID.CARET_UP
            "down" -> CodeCommandID.CARET_DOWN
            else -> null
        }
    }

    /** One group, Code's, with every shortcut that runs now (the helper can't show a disabled one). */
    fun helperGroups(context: Context, table: CodeShortcutTable): List<KeyboardShortcutGroup> {
        val items = table.all.filter { !it.hidden && PLATFORM in it.platforms && CodeShortcuts.isAvailable(it.command) }.mapNotNull { shortcut ->
            val code = keyCode(shortcut.key) ?: return@mapNotNull null
            KeyboardShortcutInfo(context.getString(title(shortcut.command)), code, meta(shortcut.modifiers))
        }
        return listOf(KeyboardShortcutGroup(context.getString(R.string.code_title), items))
    }

    /** The key code that types [key] on a US layout (the helper shows the key). */
    fun keyCode(key: String): Int? = when {
        key == "up" -> KeyEvent.KEYCODE_DPAD_UP
        key == "down" -> KeyEvent.KEYCODE_DPAD_DOWN
        key == "left" -> KeyEvent.KEYCODE_DPAD_LEFT
        key == "right" -> KeyEvent.KEYCODE_DPAD_RIGHT
        key == "f12" -> KeyEvent.KEYCODE_F12
        key == "f2" -> KeyEvent.KEYCODE_F2
        key == "/" -> KeyEvent.KEYCODE_SLASH
        key == "." -> KeyEvent.KEYCODE_PERIOD
        key == "[" -> KeyEvent.KEYCODE_LEFT_BRACKET
        key == "]" -> KeyEvent.KEYCODE_RIGHT_BRACKET
        key.length == 1 && key[0] in 'a'..'z' -> KeyEvent.KEYCODE_A + (key[0] - 'a')
        else -> null
    }

    fun meta(modifiers: Set<CodeShortcuts.Modifier>): Int {
        var meta = 0
        if (CodeShortcuts.Modifier.PRIMARY in modifiers) meta = meta or KeyEvent.META_CTRL_ON
        if (CodeShortcuts.Modifier.SHIFT in modifiers) meta = meta or KeyEvent.META_SHIFT_ON
        if (CodeShortcuts.Modifier.ALT in modifiers) meta = meta or KeyEvent.META_ALT_ON
        return meta
    }

    /** The command's title: the palette row, the helper and the bar key's label. */
    @StringRes fun title(id: CodeCommandID): Int = when (id) {
        CodeCommandID.QUICK_OPEN -> R.string.code_go_to_file
        CodeCommandID.COMMAND_PALETTE -> R.string.code_cmd_command_palette
        CodeCommandID.PROJECT_SEARCH -> R.string.code_cmd_project_search
        CodeCommandID.FIND -> R.string.code_cmd_find
        CodeCommandID.REPLACE -> R.string.code_cmd_replace
        CodeCommandID.TOGGLE_COMMENT -> R.string.code_cmd_toggle_comment
        CodeCommandID.MOVE_LINE_UP -> R.string.code_cmd_move_line_up
        CodeCommandID.MOVE_LINE_DOWN -> R.string.code_cmd_move_line_down
        CodeCommandID.DUPLICATE_LINE -> R.string.code_cmd_duplicate_line
        CodeCommandID.SELECT_NEXT_MATCH -> R.string.code_cmd_select_next_match
        CodeCommandID.INDENT -> R.string.code_cmd_indent
        CodeCommandID.OUTDENT -> R.string.code_cmd_outdent
        CodeCommandID.SAVE -> R.string.code_cmd_save
        CodeCommandID.CLOSE_TAB -> R.string.code_editor_close_tab
        CodeCommandID.NEXT_TAB -> R.string.code_cmd_next_tab
        CodeCommandID.PREVIOUS_TAB -> R.string.code_cmd_previous_tab
        CodeCommandID.UNDO -> R.string.code_cmd_undo
        CodeCommandID.REDO -> R.string.code_cmd_redo
        CodeCommandID.GO_TO_DEFINITION -> R.string.code_cmd_go_to_definition
        CodeCommandID.HOVER -> R.string.code_cmd_hover
        CodeCommandID.PROBLEMS -> R.string.code_problems
        CodeCommandID.CODE_ACTIONS -> R.string.code_cmd_code_actions
        CodeCommandID.FIND_REFERENCES -> R.string.code_cmd_find_references
        CodeCommandID.NAVIGATE_BACK -> R.string.code_cmd_navigate_back
        CodeCommandID.NAVIGATE_FORWARD -> R.string.code_cmd_navigate_forward
        CodeCommandID.RENAME -> R.string.code_cmd_rename
        CodeCommandID.FORMAT_DOCUMENT -> R.string.code_cmd_format_document
        CodeCommandID.ORGANIZE_IMPORTS -> R.string.code_cmd_organize_imports
        CodeCommandID.ASK_SENKO -> R.string.code_cmd_ask_senko
        CodeCommandID.OUTLINE -> R.string.code_outline_title
        CodeCommandID.LANGUAGE_SERVER -> R.string.code_server_palette
        CodeCommandID.TAB -> R.string.code_key_tab
        CodeCommandID.BRACE_OPEN -> R.string.code_key_brace_open
        CodeCommandID.BRACE_CLOSE -> R.string.code_key_brace_close
        CodeCommandID.PAREN_OPEN -> R.string.code_key_paren_open
        CodeCommandID.PAREN_CLOSE -> R.string.code_key_paren_close
        CodeCommandID.BRACKET_OPEN -> R.string.code_key_bracket_open
        CodeCommandID.BRACKET_CLOSE -> R.string.code_key_bracket_close
        CodeCommandID.QUOTE -> R.string.code_key_quote
        CodeCommandID.SEMICOLON -> R.string.code_key_semicolon
        CodeCommandID.CARET_LEFT -> R.string.code_key_left
        CodeCommandID.CARET_RIGHT -> R.string.code_key_right
        CodeCommandID.CARET_UP -> R.string.code_key_up
        CodeCommandID.CARET_DOWN -> R.string.code_key_down
    }
}

internal enum class CodeCaretMove { LEFT, RIGHT, UP, DOWN, LINE_START, LINE_END }

/**
 * A bar arrow or an arrow key: the primary caret one step (a selection collapses to its edge first, left or right;
 * up and down keep the caret's x where the next line reaches it), through the editor's own selection path, scrolled into
 * view. With [extend] (Shift) the head moves and the anchor stays. Physical directions: code text runs left to right in
 * every locale.
 */
internal fun moveCaret(state: CodeEditorState, move: CodeCaretMove, extend: Boolean = false) {
    val sel = state.selections.first()
    val head = sel.head
    val last = state.lineCount - 1
    val target = when (move) {
        CodeCaretMove.LINE_START -> CodePos(head.line, 0)
        CodeCaretMove.LINE_END -> CodePos(head.line, state.engineText(head.line).length)
        CodeCaretMove.LEFT -> when {
            !sel.isCaret && !extend -> sel.start
            head.col > 0 -> CodePos(head.line, grapheme(state.engineText(head.line), head.col, forward = false))
            head.line > 0 -> CodePos(head.line - 1, state.engineText(head.line - 1).length)
            else -> head
        }
        CodeCaretMove.RIGHT -> when {
            !sel.isCaret && !extend -> sel.end
            head.col < state.engineText(head.line).length -> CodePos(head.line, grapheme(state.engineText(head.line), head.col, forward = true))
            head.line < last -> CodePos(head.line + 1, 0)
            else -> head
        }
        CodeCaretMove.UP, CodeCaretMove.DOWN -> {
            val line = head.line + if (move == CodeCaretMove.UP) -1 else 1
            when {
                line < 0 -> CodePos(0, 0)
                line > last -> CodePos(last, state.engineText(last).length)
                state.lineHeight > 0f -> {
                    val x = state.textLeft + state.xOf(head.line, state.displayCol(head)) - state.scrollX
                    state.positionAt(Offset(x, line * state.lineHeight - state.scrollY + state.lineHeight / 2))
                }
                else -> CodePos(line, minOf(head.col, state.engineText(line).length))
            }
        }
    }
    state.select(listOf(if (extend) CodeSel(sel.anchor, target) else CodeSel.caret(target)))
    state.scrollCaretIntoView()
}

/** The grapheme boundary before or after [col] in [text]. */
private fun grapheme(text: String, col: Int, forward: Boolean): Int {
    val chars = BreakIterator.getCharacterInstance().apply { setText(text) }
    val at = col.coerceIn(0, text.length)
    val next = if (forward) chars.following(at) else chars.preceding(at)
    return if (next == BreakIterator.DONE) (if (forward) text.length else 0) else next
}
