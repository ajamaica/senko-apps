package com.usesenko.app.code.run

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.RadioButtonChecked
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Smartphone
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.disabled
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.senkoCard
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.foundation.shape.CircleShape
import com.usesenko.app.code.senko.CodeRunCommand
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import java.util.UUID
import com.usesenko.app.ui.components.SenkoMenuItem

/** What the editor sheet edits. */
sealed interface CodeRunEditing {
    val command: CodeRunCommand
    data class New(override val command: CodeRunCommand, val needsEdit: Boolean) : CodeRunEditing
    data class Edit(override val command: CodeRunCommand) : CodeRunEditing
}

/**
 * The Run tab (the phone's Run tab and the wide middle column's Run): the project's saved commands, Senko's suggestions
 * from the project's files, the chosen command with its whole text and where it runs, Run, then this session's runs; the
 * output panel below while a run is on screen. A run starts only from Run (`code.run.start`), which sits under the
 * command's whole text and its target, or from the output panel's Run again, which sits under the exact text and target of
 * the run it repeats: what is shown is what runs, on the machine named, every time. A suggestion's chip never runs
 * anything: it opens the editor filled in, to read, change and save. Untrusted text (commands, machine names, suggestion
 * names) is drawn through CodeVisibleText, left to right. Android has no side rail: Add command and Open Terminal are a
 * row of icon-and-label buttons. iOS twin: Code/Run/CodeRunTabView.swift.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun CodeRunTab(run: CodeRunController, onOpenTerminal: () -> Unit, modifier: Modifier = Modifier) {
    LaunchedEffect(run) { run.loadSuggestions() }
    val machines by run.machines.collectAsState()
    val context = LocalContext.current
    var selected by remember { mutableStateOf<UUID?>(null) }
    /** A target picked for a command for this session (the saved one otherwise). */
    val targets = remember { mutableStateMapOf<UUID, CodeRunTarget>() }
    var editing by remember { mutableStateOf<CodeRunEditing?>(null) }
    var machinesOpen by remember { mutableStateOf(false) }
    val commands = run.commands.commands
    // Open in Run on a command card shows that command (as it ran) until the person picks a saved one; showing runs nothing.
    val revealed = run.revealed
    LaunchedEffect(revealed) { if (revealed != null) selected = null }
    val selectedCommand = selected?.let { id -> commands.firstOrNull { it.key == id } } ?: revealed ?: commands.firstOrNull()
    fun targetOf(command: CodeRunCommand) = targets[command.key] ?: command.target
    val defaultTarget = if (run.localRunsAvailable) CodeRunTarget.Device else machines.firstOrNull()?.let { CodeRunTarget.Machine(it.id) } ?: CodeRunTarget.Device

    BoxWithConstraints(modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        // The commands above always keep 200 dp: on a short screen the panel's own minimum would leave them a sliver.
        val panelHeight = minOf(maxOf(240.dp, maxHeight * 0.45f), maxOf(maxHeight - 200.dp, maxHeight * 0.45f))
        Column(Modifier.fillMaxSize()) {
            Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).testTag("code.run.tab")) {
                Column(Modifier.fillMaxWidth().widthIn(max = 720.dp).padding(horizontal = 16.dp, vertical = 12.dp).align(Alignment.CenterHorizontally),
                    verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    CodeRunHeader(onAdd = { editing = CodeRunEditing.New(newRunCommand("", "", defaultTarget), needsEdit = false) }, onOpenTerminal)
                    if (!run.localRunsAvailable) RunNote(Icons.Outlined.Info, stringResource(R.string.code_run_no_local), "code.run.noLocal")
                    CodeRunSectionTitle(stringResource(R.string.code_run_commands))
                    if (commands.isEmpty()) {
                        Text(stringResource(R.string.code_run_empty), style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.testTag("code.run.empty"))
                    } else {
                        CommandList(run, commands, selectedCommand?.key, ::targetOf, onSelect = { selected = it.key; run.revealed = null }, onEdit = { editing = CodeRunEditing.Edit(it) })
                    }
                    Suggestions(run, onUse = { suggestion ->
                        val target = when {
                            suggestion.runsOnDevice -> CodeRunTarget.Device
                            machines.isNotEmpty() -> CodeRunTarget.Machine(machines.first().id)
                            else -> null
                        }
                        // A machine-only suggestion with no machine yet: Settings › Build machines first.
                        if (target == null) machinesOpen = true
                        else editing = CodeRunEditing.New(newRunCommand(CodeRunMessages.label(context, suggestion), suggestion.command, target),
                            needsEdit = suggestion.needsEdit)
                    })
                    selectedCommand?.let { command ->
                        RunPanel(run, command, targetOf(command), onTarget = { targets[command.key] = it }, onMachines = { machinesOpen = true })
                    }
                    History(run)
                }
            }
            if (run.current != null) {
                CodeRunOutputPanel(run, onOpenMachines = { machinesOpen = true }, modifier = Modifier.height(panelHeight))
            }
        }
    }
    editing?.let { item ->
        CodeRunCommandEditor(run, item, onMachines = { editing = null; machinesOpen = true }, onDone = { saved ->
            editing = null
            if (saved != null) { selected = saved.key; targets.remove(saved.key) }
        })
    }
    if (machinesOpen) {
        // Settings › Build machines over the tab: adding a machine, trusting or forgetting a host key happen there, never from a run.
        Dialog(onDismissRequest = { machinesOpen = false }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
            Column(Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }.testTag("code.run.machines")) {
                BuildMachinesRoute(onBack = { machinesOpen = false })
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun CodeRunHeader(onAdd: () -> Unit, onOpenTerminal: () -> Unit) {
    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp),
        itemVerticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).widthIn(min = 80.dp).semantics(mergeDescendants = true) { heading() }, verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Outlined.PlayArrow, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurface)
            Spacer(Modifier.width(SenkoSpace.s6))
            Text(stringResource(R.string.code_tab_run), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface)
        }
        CodeOutlinedAction(stringResource(R.string.code_run_add), Icons.Outlined.Add, onAdd, "code.run.add")
        // The person's own Terminal (not confined to the project: the app's Terminal, as before).
        CodeOutlinedAction(stringResource(R.string.code_open_terminal), Icons.Outlined.Terminal, onOpenTerminal, "code.run.openTerminal")
    }
}

@Composable
internal fun CodeRunSectionTitle(title: String) {
    Text(title.uppercase(), Modifier.padding(top = 6.dp).semantics { heading() }, style = MaterialTheme.typography.labelLarge,
        color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
internal fun RunNote(icon: ImageVector, text: String, tag: String) {
    Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.testTag(tag), verticalAlignment = Alignment.Top) {
        Icon(icon, null, Modifier.size(SenkoIconSize.inline).padding(top = 2.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(8.dp))
        Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun CommandList(run: CodeRunController, commands: List<CodeRunCommand>, selected: UUID?, targetOf: (CodeRunCommand) -> CodeRunTarget,
                        onSelect: (CodeRunCommand) -> Unit, onEdit: (CodeRunCommand) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current
    Column(Modifier.fillMaxWidth().senkoCard()) {
        commands.forEachIndexed { index, command ->
            val isSelected = command.key == selected
            CodeLeftToRight {
                Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f).heightIn(min = 48.dp)
                        .selectable(isSelected, role = Role.RadioButton) { onSelect(command) }
                        .testTag("code.run.command.$index"), verticalAlignment = Alignment.CenterVertically) {
                        Icon(if (isSelected) Icons.Outlined.RadioButtonChecked else Icons.Outlined.RadioButtonUnchecked, null,
                            Modifier.size(SenkoIconSize.control), tint = if (isSelected) colors.primary else colors.onSurfaceVariant)
                        Spacer(Modifier.width(SenkoSpace.s10))
                        Column {
                            Text(CodeVisibleText.plain(command.label), style = MaterialTheme.typography.titleSmall, color = colors.onSurface, maxLines = 2,
                                overflow = TextOverflow.Ellipsis)
                            Text(CodeRunMessages.targetName(context, targetOf(command), run), style = MaterialTheme.typography.bodySmall,
                                color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                    }
                    CodeOutlinedAction(stringResource(R.string.code_card_edit), Icons.Outlined.Edit, { onEdit(command) }, "code.run.command.$index.edit",
                        enabled = !(run.state.isActive && run.current?.command?.key == command.key))
                }
            }
            if (index < commands.size - 1) HorizontalDivider(color = colors.outlineVariant)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Suggestions(run: CodeRunController, onUse: (CodeRunSuggestion) -> Unit) {
    val suggestions = run.visibleSuggestions
    if (suggestions.isEmpty()) return
    val context = LocalContext.current
    Row(verticalAlignment = Alignment.CenterVertically) {
        // The old 14 frame keeps the row's height; the mark is the small token at its foot.
        Box(Modifier.size(14.dp), contentAlignment = Alignment.BottomCenter) {
            Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.small), tint = MaterialTheme.colorScheme.primary)
        }
        Spacer(Modifier.width(6.dp))
        CodeRunSectionTitle(stringResource(R.string.code_run_suggested))
    }
    Text(stringResource(R.string.code_run_suggest_help), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    CodeLeftToRight {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            suggestions.forEachIndexed { index, suggestion ->
                val block = run.unavailableReason(suggestion)
                Column(verticalArrangement = Arrangement.spacedBy(4.dp), modifier = Modifier.widthIn(max = 320.dp)) {
                    if (block == null) {
                        CodeOutlinedAction(CodeRunMessages.label(context, suggestion), ImageVector.vectorResource(R.drawable.senko_mark), { onUse(suggestion) },
                            "code.run.suggestion.$index")
                    } else {
                        // Unavailable here: drawn as a readable label (not a faded button that disappears in dark mode).
                        val colors = MaterialTheme.colorScheme
                        Row(Modifier.heightIn(min = 40.dp).border(SenkoBorder.regular, colors.outline, CircleShape).padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8)
                            .semantics(mergeDescendants = true) { disabled() }.testTag("code.run.suggestion.$index"),
                            verticalAlignment = Alignment.CenterVertically) {
                            Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.control), tint = colors.onSurfaceVariant)
                            Spacer(Modifier.width(SenkoSpace.s8))
                            Text(CodeRunMessages.label(context, suggestion), style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
                        }
                    }
                    if (block != null) {
                        Text(CodeRunMessages.blocked(context, block), style = MaterialTheme.typography.labelSmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.testTag("code.run.suggestion.$index.reason"))
                    }
                }
            }
        }
    }
}

/** The command's whole text, every character as it will run (invisible ones drawn as escapes), left to right. */
@Composable
internal fun CodeRunCommandText(command: String, tag: String, modifier: Modifier = Modifier) {
    CodeLeftToRight {
        Text(CodeVisibleText.annotated(command, MaterialTheme.colorScheme.primary), style = codeValueStyle(MaterialTheme.typography.bodySmall),
            color = MaterialTheme.colorScheme.onSurface,
            modifier = modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background, RoundedCornerShape(SenkoRadius.md))
                .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s10).testTag(tag))
    }
}

@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun RunPanel(run: CodeRunController, command: CodeRunCommand, target: CodeRunTarget, onTarget: (CodeRunTarget) -> Unit, onMachines: () -> Unit) {
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    val problem = run.blocked(command, target)
    // When the output panel opens under it, this card (its Run button included) is brought back on screen above the panel.
    val requester = remember { androidx.compose.foundation.relocation.BringIntoViewRequester() }
    LaunchedEffect(run.current?.id) {
        if (run.current == null) return@LaunchedEffect
        kotlinx.coroutines.delay(120)
        runCatching { requester.bringIntoView() }
    }
    Column(Modifier.bringIntoViewRequester(requester).fillMaxWidth().senkoCard().padding(SenkoSpace.s12).testTag("code.run.panel"),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s10)) {
        CodeLeftToRight {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(CodeVisibleText.plain(command.label), Modifier.weight(1f), style = MaterialTheme.typography.titleSmall, color = colors.onSurface,
                    maxLines = 2, overflow = TextOverflow.Ellipsis)
                Spacer(Modifier.width(8.dp))
                TargetMenu(run, target, onTarget, onMachines)
            }
        }
        CodeRunCommandText(command.command, "code.run.commandText")
        if (target is CodeRunTarget.Machine) run.machine(target.id)?.let { machine ->
            CodeLeftToRight {
                Text(CodeRunMessages.runsOn(context, machine), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                    modifier = Modifier.testTag("code.run.machineNote"))
            }
        }
        if (problem != null) RunNote(Icons.Outlined.Info, CodeRunMessages.message(context, problem, null), "code.run.blocked")
        SenkoActionButton(stringResource(R.string.code_tab_run), Icons.Outlined.PlayArrow, { run.start(command, target) },
            enabled = problem == null && !run.state.isActive, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("code.run.start"))
    }
}

@OptIn(ExperimentalComposeUiApi::class)
@Composable
// style: exception (Style composition: composes the Code secondary action opening a SenkoMenu with its rows; draws no control look of its own)
private fun TargetMenu(run: CodeRunController, target: CodeRunTarget, onTarget: (CodeRunTarget) -> Unit, onMachines: () -> Unit) {
    val context = LocalContext.current
    val machines by run.machines.collectAsState()
    var open by remember { mutableStateOf(false) }
    androidx.compose.foundation.layout.Box {
        CodeOutlinedAction(CodeRunMessages.targetName(context, target, run), if (target == CodeRunTarget.Device) Icons.Outlined.Smartphone else Icons.Outlined.Dns,
            { open = true }, "code.run.target", enabled = !run.state.isActive)
        SenkoMenu(open, { open = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }) {
            SenkoMenuItem(
                stringResource(R.string.code_run_this_device),
                onClick = { open = false; onTarget(CodeRunTarget.Device) },
                modifier = Modifier.testTag("code.run.target.device"),
                icon = Icons.Outlined.Smartphone,
                enabled = run.localRunsAvailable,
            )
            for (machine in machines) {
                SenkoMenuItem(CodeVisibleText.plain(machine.name), onClick = { open = false; onTarget(CodeRunTarget.Machine(machine.id)) },
                    modifier = Modifier.testTag("code.run.target.${machine.name}"), icon = Icons.Outlined.Dns,
                    labelMaxLines = 1, leftToRightLabel = true)
            }
            SenkoMenuItem(
                stringResource(R.string.code_run_machines_more),
                onClick = { open = false; onMachines() },
                modifier = Modifier.testTag("code.run.target.machines"),
                icon = Icons.Outlined.Settings,
            )
        }
    }
}

@Composable
private fun History(run: CodeRunController) {
    if (run.history.isEmpty()) return
    val context = LocalContext.current
    CodeRunSectionTitle(stringResource(R.string.code_run_this_session))
    CodeLeftToRight {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            run.history.forEachIndexed { index, record ->
                Row(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.testTag("code.run.history.$index"), verticalAlignment = Alignment.CenterVertically) {
                    Icon(stateIcon(record.state), null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Spacer(Modifier.width(8.dp))
                    Column {
                        Text(CodeVisibleText.plain(record.command.label), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            color = MaterialTheme.colorScheme.onSurface)
                        Text(CodeRunMessages.status(context, record), style = MaterialTheme.typography.bodySmall, maxLines = 2,
                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }
            }
        }
    }
}

internal fun stateIcon(state: CodeRunState): ImageVector = when (state) {
    is CodeRunState.Finished -> if (state.exit == 0 && state.signal == null) Icons.Outlined.CheckCircle else Icons.Outlined.ErrorOutline
    is CodeRunState.Failed, CodeRunState.Lost -> Icons.Outlined.WarningAmber
    else -> Icons.Outlined.PlayCircle
}
