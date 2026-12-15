package com.usesenko.app.office.sheets

import android.content.Context
import android.view.KeyboardShortcutGroup
import android.view.KeyboardShortcutInfo
import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.office.core.OfficeShortcuts
import com.usesenko.app.office.core.OfficeShortcuts.SheetCommand
import com.usesenko.app.office.core.OfficeShortcuts.SheetGroup
import com.usesenko.app.office.editor.OfficeKeys

/**
 * The Sheets grid's keyboard shortcuts (R3 Part 2): what each command of [OfficeShortcuts.SHEETS] does on the model,
 * and the Meta+/ helper's groups, the way Docs registers its own (OfficeKeys). iOS mirror: SheetsKeyCommands.
 */
internal object SheetKeys {
    private const val PLATFORM = "android"

    /**
     * Runs [command] on [model]. True when the key is taken (also when it does nothing now: Paste Values with nothing
     * copied, a format on a read-only file). Held keys repeat only moves, extends, Undo and Redo. [arrow]: the key was
     * an arrow, which a right-to-left sheet mirrors.
     */
    fun perform(model: SheetsModel, command: SheetCommand, rtl: Boolean, arrow: Boolean, repeat: Boolean): Boolean {
        val repeats = command in REPEATING
        if (repeat && !repeats) return true
        when (command) {
            SheetCommand.BOLD -> model.toggle(SheetFormats.Toggle.BOLD)
            SheetCommand.ITALIC -> model.toggle(SheetFormats.Toggle.ITALIC)
            SheetCommand.UNDERLINE -> model.toggle(SheetFormats.Toggle.UNDERLINE)
            SheetCommand.CUT -> if (model.commands.enabled("edit.cut")) model.copy(cut = true)
            SheetCommand.COPY -> if (model.commands.enabled("edit.copy")) model.copy(cut = false)
            SheetCommand.PASTE -> {
                model.refreshClipboard()
                if (model.commands.enabled("edit.paste") && model.clipboardHasText) model.paste()
            }
            SheetCommand.PASTE_VALUES -> if (model.commands.enabled("edit.pasteSpecial")) model.pasteValues()
            SheetCommand.UNDO -> model.undo()
            SheetCommand.REDO -> model.redo()
            SheetCommand.FILL_DOWN -> model.fillKey(down = true)
            SheetCommand.FILL_RIGHT -> model.fillKey(down = false)
            SheetCommand.CLEAR -> model.clear()
            SheetCommand.EDIT_CELL -> model.beginEdit()
            SheetCommand.CANCEL -> return model.escape()
            SheetCommand.SELECT_ALL -> model.selectAll()
            SheetCommand.MOVE_DOWN -> model.move(SheetsModel.Move.DOWN)
            SheetCommand.MOVE_UP -> model.move(SheetsModel.Move.UP)
            SheetCommand.MOVE_RIGHT -> model.move(if (rtl && arrow) SheetsModel.Move.LEFT else SheetsModel.Move.RIGHT)
            SheetCommand.MOVE_LEFT -> model.move(if (rtl && arrow) SheetsModel.Move.RIGHT else SheetsModel.Move.LEFT)
            SheetCommand.EXTEND_DOWN -> model.extend(SheetsModel.Move.DOWN)
            SheetCommand.EXTEND_UP -> model.extend(SheetsModel.Move.UP)
            SheetCommand.EXTEND_RIGHT -> model.extend(if (rtl) SheetsModel.Move.LEFT else SheetsModel.Move.RIGHT)
            SheetCommand.EXTEND_LEFT -> model.extend(if (rtl) SheetsModel.Move.RIGHT else SheetsModel.Move.LEFT)
        }
        return true
    }

    /**
     * What a key that is no shortcut types into the cell: its character ([codePoint], the layout's, with AltGr
     * applied), or null. Ctrl alone is a shortcut's, and Meta is the system's; but AltGr arrives as Alt, or as
     * Ctrl+Alt, and types ("Ł", "€", "@" on Polish, German, French and Spanish layouts), so Alt always may.
     */
    fun typed(codePoint: Int, ctrl: Boolean, alt: Boolean, meta: Boolean): String? {
        if (meta || (ctrl && !alt)) return null
        if (codePoint < 0x20 || codePoint == 0x7F || !Character.isValidCodePoint(codePoint)) return null
        return String(Character.toChars(codePoint))
    }

    private val REPEATING = setOf(
        SheetCommand.UNDO, SheetCommand.REDO, SheetCommand.MOVE_DOWN, SheetCommand.MOVE_UP, SheetCommand.MOVE_RIGHT, SheetCommand.MOVE_LEFT,
        SheetCommand.EXTEND_DOWN, SheetCommand.EXTEND_UP, SheetCommand.EXTEND_RIGHT, SheetCommand.EXTEND_LEFT,
    )

    /** One group per SheetGroup, localized; hidden keys left out. */
    fun helperGroups(context: Context): List<KeyboardShortcutGroup> = SheetGroup.entries.map { group ->
        val items = OfficeShortcuts.SHEETS.filter { it.group == group }.flatMap { shortcut ->
            shortcut.keys.filter { !it.hidden && PLATFORM in it.platforms }.mapNotNull { key ->
                val code = OfficeKeys.keyCode(key.key) ?: return@mapNotNull null
                KeyboardShortcutInfo(context.getString(title(shortcut.command)), code, OfficeKeys.meta(key.modifiers))
            }
        }
        KeyboardShortcutGroup(context.getString(groupTitle(group)), items)
    }

    @StringRes fun groupTitle(group: SheetGroup): Int = when (group) {
        SheetGroup.FORMAT -> R.string.sheets_shortcuts_format
        SheetGroup.CLIPBOARD -> R.string.sheets_shortcuts_clipboard
        SheetGroup.EDIT -> R.string.sheets_shortcuts_edit
        SheetGroup.MOVE -> R.string.sheets_shortcuts_move
    }

    /** The command's label: its button's or menu item's own string where it has one. */
    @StringRes fun title(command: SheetCommand): Int = when (command) {
        SheetCommand.BOLD -> R.string.office_bold
        SheetCommand.ITALIC -> R.string.office_italic
        SheetCommand.UNDERLINE -> R.string.office_underline
        SheetCommand.CUT -> R.string.sheets_menu_cut
        SheetCommand.COPY -> R.string.sheets_menu_copy
        SheetCommand.PASTE -> R.string.sheets_menu_paste
        SheetCommand.PASTE_VALUES -> R.string.sheets_menu_paste_values
        SheetCommand.UNDO -> R.string.sheets_undo
        SheetCommand.REDO -> R.string.sheets_redo
        SheetCommand.FILL_DOWN -> R.string.sheets_menu_fill_down
        SheetCommand.FILL_RIGHT -> R.string.sheets_menu_fill_right
        SheetCommand.CLEAR -> R.string.sheets_menu_clear
        SheetCommand.EDIT_CELL -> R.string.sheets_key_edit_cell
        SheetCommand.CANCEL -> R.string.sheets_key_cancel
        SheetCommand.SELECT_ALL -> android.R.string.selectAll
        SheetCommand.MOVE_DOWN -> R.string.sheets_key_move_down
        SheetCommand.MOVE_UP -> R.string.sheets_key_move_up
        SheetCommand.MOVE_RIGHT -> R.string.sheets_key_move_right
        SheetCommand.MOVE_LEFT -> R.string.sheets_key_move_left
        SheetCommand.EXTEND_DOWN -> R.string.sheets_key_extend_down
        SheetCommand.EXTEND_UP -> R.string.sheets_key_extend_up
        SheetCommand.EXTEND_RIGHT -> R.string.sheets_key_extend_right
        SheetCommand.EXTEND_LEFT -> R.string.sheets_key_extend_left
    }
}
