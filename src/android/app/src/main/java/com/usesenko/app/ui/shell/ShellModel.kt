package com.usesenko.app.ui.shell

import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.components.SenkoEditorApp
import com.usesenko.app.ui.theme.SenkoControl

// What the shared top of the app shells draws (docs/design/senko-style.md, "App shell top"): plain values each editor
// fills in. iOS twin: SenkoShell/AppShell/ShellModel.swift.

/** The shared top's documented sizes. */
object ShellMetrics {
    /** The bar's least height: it grows with the text. */
    val bar = SenkoControl.hitArea
    /** The menu's popover, on wide. */
    val menuWidth = 320.dp
    /** The least bar the labelled Ask Senko fits in beside a title; under it the pill is the mark alone. */
    val askPillMinBar = 600.dp
}

/** The top's two forms on Android, which has no side rail. */
enum class ShellTopForm { Phone, Wide }

/** What the bar has for Ask Senko: the mark, the pill, or nothing where another place has it (a ribbon). */
enum class ShellAskForm { Button, Pill, None }

/** The open document, as the title shows it. */
data class ShellDocument(
    val app: SenkoEditorApp,
    val name: String,
    val state: String,
    val stateIsError: Boolean = false,
    /** A few words between the name and the state (Code: the Git branch). */
    val detail: String? = null,
)

/** The commands every editor's shell offers: close, undo, redo and Ask Senko. */
class ShellCommands(
    val close: () -> Unit,
    val undo: () -> Unit,
    val redo: () -> Unit,
    val canUndo: Boolean,
    val canRedo: Boolean,
    val ask: () -> Unit,
    /** Off while closing would lose something still being made (Videos: a voice-over recording). */
    val canClose: Boolean = true,
    /** Off while the app has nothing to ask about yet, or Senko couldn't work. */
    val canAsk: Boolean = true,
    val askWorking: Boolean = false,
    val askOpen: Boolean = false,
    /** Ask Senko also puts the open panel away (Code), so its pill looks on while the panel is open. */
    val askToggles: Boolean = false,
    /** False for a document that can't be changed: the bar has no Undo, Redo or Ask Senko. */
    val editable: Boolean = true,
)

/** The test tags of the top's controls. [menu] and [keyboard] begin the menu's and the keyboard bar's (`office.menu.share`). */
data class ShellIds(
    val close: String,
    val title: String,
    val undo: String,
    val redo: String,
    val ask: String,
    val action: String,
    val menu: String,
    val keyboard: String,
) {
    companion object {
        /** Every tag under one [prefix]. */
        fun under(prefix: String) = ShellIds("$prefix.close", "$prefix.title", "$prefix.undo", "$prefix.redo", "$prefix.ask",
            "$prefix.action", "$prefix.menu", "$prefix.keyboard")

        val office = under("office")
    }
}

/** One row of a shell menu. */
class ShellMenuRow(
    val id: String,
    val title: String,
    val icon: ImageVector,
    val value: String? = null,
    /** Not null: the row is a choice, checked while true. */
    val isOn: Boolean? = null,
    val destructive: Boolean = false,
    /** Off, the row stays in its place, dimmed. */
    val enabled: Boolean = true,
    val action: () -> Unit,
)

/** An editor's own action in the shell, with its menu rows when a long press opens some. */
class ShellAction(
    val title: String,
    val icon: ImageVector,
    val enabled: Boolean = true,
    val menu: List<ShellMenuRow> = emptyList(),
    val action: () -> Unit,
)
