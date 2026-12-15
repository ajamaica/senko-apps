package com.usesenko.app.office.editor

import android.content.Context
import android.view.KeyEvent
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.core.OfficeShortcuts

/**
 * The hardware keyboard's Office shortcuts (SPEC "Wide layout, ribbon, shortcuts and pointer" 7;
 * plan rulings 9–11, 16 and 17): a key event matched against [OfficeShortcuts] and run through
 * [OfficeEditorModel.perform], so a shortcut does exactly what its button does. The page
 * (DocsCanvasView) and, for focus elsewhere in the window, the Activity route Ctrl keys here. iOS mirror: OfficeKeyCommands.swift.
 */
internal object OfficeKeys {
    private const val PLATFORM = "android"

    /** The base character of the key on its layout (KeyCharacterMap.get(keyCode, 0)), lowercased, or "tab". */
    fun key(event: KeyEvent): String? {
        if (event.keyCode == KeyEvent.KEYCODE_TAB) return "tab"
        val character = event.keyCharacterMap.get(event.keyCode, 0) and android.view.KeyCharacterMap.COMBINING_ACCENT_MASK
        if (character == 0 || Character.isISOControl(character)) return null
        return String(Character.toChars(character)).lowercase()
    }

    /**
     * The key as the Sheets table names it (OfficeShortcuts.SHEETS): Return, Escape, Delete, Backspace, F2, Space (the
     * Videos table's) and the arrows by name, every other key as [key] reads it.
     */
    fun namedKey(event: KeyEvent): String? = when (event.keyCode) {
        KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> "enter"
        KeyEvent.KEYCODE_SPACE -> "space"
        KeyEvent.KEYCODE_ESCAPE -> "escape"
        KeyEvent.KEYCODE_FORWARD_DEL -> "delete"
        KeyEvent.KEYCODE_DEL -> "backspace"
        KeyEvent.KEYCODE_F2 -> "f2"
        KeyEvent.KEYCODE_DPAD_UP -> "up"
        KeyEvent.KEYCODE_DPAD_DOWN -> "down"
        KeyEvent.KEYCODE_DPAD_LEFT -> "left"
        KeyEvent.KEYCODE_DPAD_RIGHT -> "right"
        else -> key(event)
    }

    /** Ctrl is Primary; Shift and Alt are themselves. */
    fun modifiers(event: KeyEvent): Set<OfficeShortcuts.Modifier> = buildSet {
        if (event.isCtrlPressed) add(OfficeShortcuts.Modifier.PRIMARY)
        if (event.isShiftPressed) add(OfficeShortcuts.Modifier.SHIFT)
        if (event.isAltPressed) add(OfficeShortcuts.Modifier.ALT)
    }

    /**
     * Matches [event] and performs its command on [model]. True when it is an Office shortcut, which is
     * consumed even when refused (nothing happens, nothing is recorded, and TextView doesn't act on it,
     * as with Ctrl+Z and nothing to undo) or held (a repeat acts only for Undo and Redo, ruling 17).
     * False for anything else: other keys, Meta (the system's), Tab and Shift-Tab (they keep the cell's
     * own key path) and Select All (the platform's).
     */
    fun handle(event: KeyEvent, model: OfficeEditorModel, inCell: Boolean): Boolean {
        if (event.action != KeyEvent.ACTION_DOWN || event.isMetaPressed || event.isFunctionPressed) return false
        val key = key(event) ?: return false
        if (key == "tab") return false
        val command = OfficeShortcuts.match(key, modifiers(event), PLATFORM, inCell) ?: return false
        if (OfficeShortcuts.ALL.first { it.command == command }.native) return false
        if (event.repeatCount > 0 && command != OfficeCommand.UNDO && command != OfficeCommand.REDO) return true
        model.perform(command)
        return true
    }

    /**
     * Whether [event] is an Undo or Redo key (Ctrl+Z, Ctrl+Shift+Z, Ctrl+Y). While the keyboard composes these
     * are refused outright: TextView's own Ctrl+Z handling would otherwise reach onTextContextMenuItem(undo),
     * which is the model's Undo, and swap a snapshot in under the live composition (final review 2).
     */
    fun isHistory(event: KeyEvent): Boolean {
        if (event.isMetaPressed || event.isFunctionPressed) return false
        val key = key(event) ?: return false
        val command = OfficeShortcuts.match(key, modifiers(event), PLATFORM, inCell = false) ?: return false
        return command == OfficeCommand.UNDO || command == OfficeCommand.REDO
    }

    /** Whether the keyboard is composing in [text] (a composing span): then Ctrl keys are the input method's (Japanese conversion). */
    fun composing(text: CharSequence?): Boolean =
        text is android.text.Spannable && android.view.inputmethod.BaseInputConnection.getComposingSpanStart(text) >= 0

    /** One group per OfficeShortcuts.Group, localized; hidden keys and native commands left out (SPEC 7, "Discoverability"). */
    fun helperGroups(context: Context): List<KeyboardShortcutGroup> = OfficeShortcuts.Group.entries.map { group ->
        val items = OfficeShortcuts.ALL.filter { it.group == group && !it.native }.flatMap { shortcut ->
            shortcut.keys.filter { !it.hidden && PLATFORM in it.platforms }.mapNotNull { key ->
                val code = keyCode(key.key) ?: return@mapNotNull null
                KeyboardShortcutInfo(context.getString(title(shortcut.command)), code, meta(key.modifiers))
            }
        }
        KeyboardShortcutGroup(context.getString(groupTitle(group)), items)
    }

    /** The key code that types [key] on a US layout (the helper shows the key); the Sheets table's named keys too. */
    fun keyCode(key: String): Int? = when {
        key == "tab" -> KeyEvent.KEYCODE_TAB
        key == "enter" -> KeyEvent.KEYCODE_ENTER
        key == "escape" -> KeyEvent.KEYCODE_ESCAPE
        key == "delete" -> KeyEvent.KEYCODE_FORWARD_DEL
        key == "backspace" -> KeyEvent.KEYCODE_DEL
        key == "f2" -> KeyEvent.KEYCODE_F2
        key == "space" -> KeyEvent.KEYCODE_SPACE
        key == "up" -> KeyEvent.KEYCODE_DPAD_UP
        key == "down" -> KeyEvent.KEYCODE_DPAD_DOWN
        key == "left" -> KeyEvent.KEYCODE_DPAD_LEFT
        key == "right" -> KeyEvent.KEYCODE_DPAD_RIGHT
        key == "=" -> KeyEvent.KEYCODE_EQUALS
        key == "+" -> KeyEvent.KEYCODE_PLUS
        key == "[" -> KeyEvent.KEYCODE_LEFT_BRACKET
        key == "]" -> KeyEvent.KEYCODE_RIGHT_BRACKET
        key.length == 1 && key[0] in '0'..'9' -> KeyEvent.KEYCODE_0 + (key[0] - '0')
        key.length == 1 && key[0] in 'a'..'z' -> KeyEvent.KEYCODE_A + (key[0] - 'a')
        else -> null
    }

    fun meta(modifiers: Set<OfficeShortcuts.Modifier>): Int {
        var meta = 0
        if (OfficeShortcuts.Modifier.PRIMARY in modifiers) meta = meta or KeyEvent.META_CTRL_ON
        if (OfficeShortcuts.Modifier.SHIFT in modifiers) meta = meta or KeyEvent.META_SHIFT_ON
        if (OfficeShortcuts.Modifier.ALT in modifiers) meta = meta or KeyEvent.META_ALT_ON
        return meta
    }

    @StringRes private fun groupTitle(group: OfficeShortcuts.Group): Int = when (group) {
        OfficeShortcuts.Group.TEXT -> R.string.office_shortcuts_text
        OfficeShortcuts.Group.PARAGRAPH -> R.string.office_shortcuts_paragraph
        OfficeShortcuts.Group.STYLES -> R.string.office_format_styles
        OfficeShortcuts.Group.EDIT -> R.string.office_shortcuts_edit
        OfficeShortcuts.Group.TABLE -> R.string.office_table
    }

    /** The command's label: its button's own string. */
    @StringRes private fun title(command: OfficeCommand): Int = when (command) {
        OfficeCommand.BOLD -> R.string.office_bold
        OfficeCommand.ITALIC -> R.string.office_italic
        OfficeCommand.UNDERLINE -> R.string.office_underline
        OfficeCommand.STRIKETHROUGH -> R.string.office_strike
        OfficeCommand.SUBSCRIPT -> R.string.office_subscript
        OfficeCommand.SUPERSCRIPT -> R.string.office_superscript
        OfficeCommand.UNDO -> R.string.office_undo
        OfficeCommand.REDO -> R.string.office_redo
        OfficeCommand.FIND -> R.string.office_find_and_replace
        OfficeCommand.SELECT_ALL -> android.R.string.selectAll
        OfficeCommand.ALIGN_LEFT -> R.string.office_align_left
        OfficeCommand.ALIGN_CENTER -> R.string.office_align_center
        OfficeCommand.ALIGN_RIGHT -> R.string.office_align_right
        OfficeCommand.JUSTIFY -> R.string.office_align_justify
        OfficeCommand.BULLETS -> R.string.office_bullets
        OfficeCommand.NUMBERING -> R.string.office_numbering
        OfficeCommand.INDENT -> R.string.office_indent_increase
        OfficeCommand.OUTDENT -> R.string.office_indent_decrease
        OfficeCommand.HEADING1 -> R.string.office_style_heading1
        OfficeCommand.HEADING2 -> R.string.office_style_heading2
        OfficeCommand.HEADING3 -> R.string.office_style_heading3
        OfficeCommand.NORMAL -> R.string.office_style_normal
        OfficeCommand.NEXT_CELL -> R.string.office_next_cell
        OfficeCommand.PREVIOUS_CELL -> R.string.office_previous_cell
    }
}
