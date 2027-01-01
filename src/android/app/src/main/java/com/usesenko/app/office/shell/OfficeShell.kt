package com.usesenko.app.office.shell

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.unit.Constraints
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoToolDock
import com.usesenko.app.ui.components.SenkoToolDockItem
import com.usesenko.app.ui.shell.ShellAction
import com.usesenko.app.ui.shell.ShellAskForm
import com.usesenko.app.ui.shell.ShellBar
import com.usesenko.app.ui.shell.ShellCommands
import com.usesenko.app.ui.shell.ShellDocument
import com.usesenko.app.ui.shell.ShellIds
import com.usesenko.app.ui.shell.ShellMenu
import com.usesenko.app.ui.shell.ShellMenuState
import com.usesenko.app.ui.shell.ShellSystemBars
import com.usesenko.app.ui.shell.holdsPlace
import com.usesenko.app.ui.shell.ShellTopForm
import com.usesenko.app.ui.theme.SenkoBorder
import androidx.compose.ui.platform.testTag

/**
 * An editor's tool groups and the one that is open. [onTop] gets where the panel's sheet rests on screen (px), 0: none.
 * [elsewhere]: the editor draws the panel itself, in a place of its own (Slides' second pane on a fold), so the shell
 * neither shows nor closes it.
 */
class OfficeTools(
    val groups: List<OfficeToolGroup>,
    val open: String?,
    val onOpen: (String?) -> Unit,
    val onTop: (Float) -> Unit = {},
    val elsewhere: Boolean = false,
    val body: @Composable (String) -> Unit,
)

/**
 * The frame of a document editor (docs/design/senko-style.md, "Office app shell"): the document bar, the [ribbon] on wide,
 * the app's [topStrip], the [canvas], its [bottomStrip], then the tool dock on phones with its panel. The editor fills the
 * slots and draws no bars of its own. [beside] narrows everything under the bar for a panel next to it; [over] is drawn
 * over that area (Ask Senko), and over the bar too with [overBar]: a short window with the keyboard up has no room for a
 * panel under it. iOS twin: Office/Shell/OfficeShell.swift.
 */
@Composable
fun OfficeShell(
    form: ShellTopForm,
    document: ShellDocument,
    commands: ShellCommands,
    menu: ShellMenu,
    menuState: ShellMenuState,
    modifier: Modifier = Modifier,
    tools: OfficeTools? = null,
    action: ShellAction? = null,
    isEditingText: Boolean = false,
    beside: Modifier = Modifier,
    overBar: Boolean = false,
    ribbon: (@Composable () -> Unit)? = null,
    topStrip: (@Composable ColumnScope.() -> Unit)? = null,
    bottomStrip: (@Composable ColumnScope.() -> Unit)? = null,
    over: @Composable BoxScope.() -> Unit = {},
    canvas: @Composable BoxScope.() -> Unit,
) {
    ShellSystemBars()
    val colors = MaterialTheme.colorScheme
    val line = @Composable { HorizontalDivider(thickness = SenkoBorder.regular, color = colors.outlineVariant) }
    val sides = WindowInsets.systemBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Horizontal)
    var bar by remember { mutableIntStateOf(0) }
    Column(modifier.fillMaxSize().background(colors.background).windowInsetsPadding(sides)) {
        ShellBar(form, document, commands, ShellIds.office, if (form == ShellTopForm.Wide && ribbon != null) ShellAskForm.None else ShellAskForm.Button,
            menu, menuState, Modifier.onSizeChanged { bar = it.height }.windowInsetsPadding(WindowInsets.statusBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Top)), action)
        BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
            val place = OfficeShellRules.panelPlace(form, maxWidth.value.toDouble())
            val gives = tools?.elsewhere != true && OfficeShellRules.closesPanel(place, isEditingText, commands.askOpen)
            LaunchedEffect(gives) { if (gives && tools?.open != null) tools.onOpen(null) }
            val open = tools?.open?.takeIf { !gives && !tools.elsewhere }
            // While Ask Senko is open only its panel avoids the keyboard: the canvas keeps its size under it.
            BoxWithConstraints(Modifier.fillMaxSize().then(beside).then(if (commands.askOpen) Modifier else Modifier.imePadding())) {
                val room = maxHeight
                Column(Modifier.fillMaxSize()) {
                    if (form == ShellTopForm.Wide && ribbon != null) ribbon()
                    Row(Modifier.weight(1f).fillMaxWidth().windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom))) {
                        Column(Modifier.weight(1f).fillMaxHeight()) {
                            if (topStrip != null) { topStrip(); line() }
                            Box(Modifier.weight(1f).fillMaxWidth().clipToBounds(), content = canvas)
                            if (bottomStrip != null) { line(); bottomStrip() }
                            // Under Ask Senko's sheet the dock goes but keeps its room, so the canvas doesn't move; beside a
                            // panel the canvas has that room.
                            val dock = OfficeShellRules.showsDock(form, isEditingText, commands.askOpen)
                            val covered = commands.askOpen && beside == Modifier && OfficeShellRules.showsDock(form, isEditingText, askOpen = false)
                            if (tools != null && (dock || covered)) Dock(tools, action, Modifier.holdsPlace(dock))
                        }
                        if (open != null && place == OfficeShellRules.PanelPlace.Side) OfficeSideTools(tools.groups, open, tools.onOpen, tools.body)
                    }
                }
                if (tools != null) OfficeToolSheet(
                    tools.groups, open?.takeIf { place == OfficeShellRules.PanelPlace.Sheet }, tools.onOpen, room,
                    WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding(), tools.onTop,
                    Modifier.align(Alignment.BottomCenter), tools.body,
                )
            }
            Box(Modifier.fillMaxSize().layout { measurable, constraints ->
                val above = if (overBar) bar else 0
                val placeable = measurable.measure(Constraints.fixed(constraints.maxWidth, constraints.maxHeight + above))
                layout(constraints.maxWidth, constraints.maxHeight) { placeable.place(0, -above) }
            }, content = over)
        }
    }
}

@Composable
private fun Dock(tools: OfficeTools, action: ShellAction?, modifier: Modifier) = SenkoToolDock(
    tools.groups.map { group ->
        SenkoToolDockItem(group.title, group.icon, group.tag, selected = tools.open == group.id, enabled = group.enabled) {
            tools.onOpen(if (tools.open == group.id) null else group.id)
        }
    } + listOfNotNull(action?.let {
        SenkoToolDockItem(it.title, it.icon, ShellIds.office.action, enabled = it.enabled, isAction = true, holdMenu = if (it.menu.isEmpty()) null else { close ->
            for (row in it.menu) SenkoMenuItem(row.title, { close(); row.action() }, Modifier.testTag(row.id), row.icon, row.enabled)
        }, onClick = it.action)
    }),
    modifier.testTag("office.toolBar"),
)
