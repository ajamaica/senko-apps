package com.usesenko.app.ui.shell

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.unit.Dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoAskButton
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoEditorTitleButton
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace

/**
 * The bar of an app shell (docs/design/senko-style.md, "App shell top"): ✕, the title, Undo, Redo, on wide the app's
 * [action], and Ask Senko as [ask] says, on `paper` over a hairline. The title opens the [menu]: a sheet on phone, a popover
 * under the title on wide. [titleEnd]: where the title ends, from the bar's start, so it keeps to one side of a book fold.
 * Window insets are the shell's. iOS twin: SenkoShell/AppShell/ShellBar.swift.
 */
@Composable
fun ShellBar(
    form: ShellTopForm,
    document: ShellDocument,
    commands: ShellCommands,
    ids: ShellIds,
    ask: ShellAskForm,
    menu: ShellMenu,
    menuState: ShellMenuState,
    modifier: Modifier = Modifier,
    action: ShellAction? = null,
    titleEnd: Dp? = null,
) {
    val colors = MaterialTheme.colorScheme
    Column(modifier.fillMaxWidth().background(colors.background)) {
        BoxWithConstraints {
            val labelled = ask == ShellAskForm.Pill && maxWidth >= ShellMetrics.askPillMinBar
            Row(
                Modifier.fillMaxWidth().heightIn(min = ShellMetrics.bar).padding(horizontal = SenkoSpace.s8),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SenkoCloseButton(commands.close, Modifier.testTag(ids.close), enabled = commands.canClose)
                val title = if (titleEnd == null) Modifier.weight(1f)
                    else Modifier.width((titleEnd - SenkoSpace.s8 - SenkoControl.hitArea).coerceAtLeast(SenkoSpace.s0))
                Box(title.padding(horizontal = SenkoSpace.s4)) {
                    SenkoEditorTitleButton(document.app, document.name, document.state, { menuState.open = true },
                        Modifier.testTag(ids.title), document.stateIsError, document.detail)
                    if (menuState.open) ShellMenuView(document, menu, ids, menuState, popover = form == ShellTopForm.Wide)
                }
                if (titleEnd != null) Spacer(Modifier.weight(1f))
                if (commands.editable) {
                    SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.office_undo), commands.undo,
                        enabled = commands.canUndo, modifier = Modifier.testTag(ids.undo))
                    SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.office_redo), commands.redo,
                        enabled = commands.canRedo, modifier = Modifier.testTag(ids.redo))
                }
                if (form == ShellTopForm.Wide && action != null) ShellBarAction(action, ids.action)
                if (commands.editable && ask != ShellAskForm.None) ShellAsk(commands, ids.ask, labelled)
            }
        }
        HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant)
    }
}

/** Ask Senko in an app shell: the ember mark, its ring turning while Senko works; [labelled], the pill with its name. */
@Composable
fun ShellAsk(commands: ShellCommands, tag: String, labelled: Boolean = false, modifier: Modifier = Modifier) {
    val name = stringResource(R.string.office_ask)
    SenkoAskButton(
        name, commands.ask,
        modifier.semantics { selected = commands.askOpen }.askSenkoWorkingState(commands.askWorking).testTag(tag),
        label = if (labelled) name else null, enabled = commands.canAsk, working = commands.askWorking, promoted = labelled,
    )
}

@Composable
private fun ShellBarAction(action: ShellAction, tag: String) {
    var held by remember { mutableStateOf(false) }
    Box {
        SenkoIconButton(action.icon, action.title, action.action, enabled = action.enabled, modifier = Modifier.testTag(tag),
            tone = SenkoIconTone.Ember, onLongClick = if (action.menu.isEmpty()) null else ({ held = true }))
        ShellRowsMenu(held, { held = false }, action.menu, alignEnd = true)
    }
}

/** A menu of [rows], each closing it as it runs (the action's long press, Export's formats). */
// style: exception (Style composition: fills SenkoMenu with SenkoMenuItem rows; draws no menu look of its own)
@OptIn(ExperimentalComposeUiApi::class)
@Composable
internal fun ShellRowsMenu(expanded: Boolean, close: () -> Unit, rows: List<ShellMenuRow>, alignEnd: Boolean = false,
    top: @Composable () -> Unit = {}) {
    SenkoMenu(expanded, close, Modifier.semantics { testTagsAsResourceId = true }, alignEnd = alignEnd) {
        top()
        for (row in rows) SenkoMenuItem(
            row.title, { close(); row.action() }, Modifier.testTag(row.id), row.icon, row.enabled,
            tone = if (row.destructive) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
        )
    }
}
