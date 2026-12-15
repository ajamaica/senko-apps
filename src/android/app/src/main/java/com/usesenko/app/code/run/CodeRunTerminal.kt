package com.usesenko.app.code.run

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.automirrored.outlined.HelpOutline
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Smartphone
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodeOutlinedAction
import com.usesenko.app.ui.terminal.canvas.TerminalInputView
import com.usesenko.app.ui.terminal.canvas.TerminalNativeViewCompose
import com.usesenko.app.ui.terminal.canvas.rememberTerminalInputController
import com.usesenko.app.ui.terminal.emulator.TerminalPalette

/**
 * Under the Run tab while a run is on screen: the exact command text and target of that run (a build machine by name and
 * address and work folder, whole), what it is doing (saving, copying with its count, running, how it ended), Stop while it
 * runs, then Run again under the whole command text once it ended: it runs exactly that shown text on that shown target,
 * stays off until the panel was scrolled to the command's end (an unmeasured panel counts as not there yet), and is off
 * with the reason when the machine's name, address, account or work folder changed; a notice when it failed, then its
 * terminal.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun CodeRunOutputPanel(run: CodeRunController, onOpenMachines: () -> Unit, modifier: Modifier = Modifier) {
    val record = run.current ?: return
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    val state = run.state
    // A run that ended before anything ran (a refused host key, a failed save) has no terminal to show: its notice takes the room.
    val showsTerminal = state.isActive || run.hasOutput || state is CodeRunState.Finished
    val scroll = rememberScrollState()
    // The command's end has been on screen: the panel was measured and scrolled to its end (or it all fits).
    var readToEnd by remember(record.id) { mutableStateOf(false) }
    LaunchedEffect(record.id, scroll.value, scroll.maxValue) {
        if (scroll.maxValue != Int.MAX_VALUE && scroll.value >= scroll.maxValue) readToEnd = true
    }
    Column(modifier.fillMaxWidth().background(colors.background)) {
        HorizontalDivider(color = colors.outlineVariant)
        Column(Modifier.fillMaxWidth().then(if (showsTerminal) Modifier.heightIn(max = 260.dp) else Modifier.weight(1f, fill = false))
            .verticalScroll(scroll).padding(horizontal = 12.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            CodeLeftToRight {
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalArrangement = Arrangement.spacedBy(8.dp),
                    itemVerticalAlignment = Alignment.CenterVertically) {
                    Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                        if (state.isActive) { SenkoSpinner(); Spacer(Modifier.width(SenkoSpace.s10)) }
                        Column {
                            Text(CodeVisibleText.plain(record.command.label), style = MaterialTheme.typography.titleSmall, color = colors.onSurface,
                                maxLines = 1, overflow = TextOverflow.Ellipsis)
                            if (state !is CodeRunState.Failed && state != CodeRunState.Lost) {
                                Text(CodeRunMessages.status(context, record), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                                    maxLines = 2, modifier = Modifier.testTag(if (state is CodeRunState.Finished) "code.run.exit" else "code.run.status"))
                            }
                        }
                    }
                    if (state.isActive) {
                        CodeOutlinedAction(stringResource(R.string.code_run_stop), Icons.Outlined.Stop, { run.stop() }, "code.run.stop",
                            enabled = state != CodeRunState.Stopping)
                    }
                }
            }
            // What this run is: its exact text and where it ran (what Run again runs).
            CodeLeftToRight {
                Row(Modifier.semantics(mergeDescendants = true) {}.testTag("code.run.output.target"), verticalAlignment = Alignment.CenterVertically) {
                    Icon(if (record.machine == null) Icons.Outlined.Smartphone else Icons.Outlined.Dns, null, Modifier.size(SenkoIconSize.inline), tint = colors.onSurfaceVariant)
                    Spacer(Modifier.width(6.dp))
                    val machine = record.machine
                    if (machine == null) Text(stringResource(R.string.code_run_this_device), style = MaterialTheme.typography.bodySmall, color = colors.onSurface)
                    else {
                        // Name, address and work folder whole: they are where Run again runs (never cut mid-value).
                        Column {
                            Text(CodeVisibleText.plain(machine.name), style = MaterialTheme.typography.bodySmall, color = colors.onSurface)
                            Text(CodeVisibleText.plain(machine.address), style = codeValueStyle(MaterialTheme.typography.bodySmall), color = colors.onSurfaceVariant)
                            if (machine.workFolder.isNotEmpty()) {
                                Text(CodeVisibleText.plain(machine.workFolder), style = codeValueStyle(MaterialTheme.typography.bodySmall),
                                    color = colors.onSurfaceVariant, modifier = Modifier.testTag("code.run.output.workFolder"))
                            }
                        }
                    }
                }
            }
            // Said before the command, where it is seen first: Run again waits under its end.
            if (!state.isActive && !readToEnd && run.againBlock() == null) {
                RunNote(Icons.Outlined.Info, stringResource(R.string.code_run_again_scroll), "code.run.again.scroll")
            }
            CodeRunCommandText(record.command.command, "code.run.output.command")
            if (!state.isActive) {
                // Under the whole command text, never above a clipped box.
                val block = run.againBlock()
                CodeOutlinedAction(stringResource(R.string.code_run_again), Icons.Outlined.Refresh, { if (readToEnd) run.runAgain() }, "code.run.again",
                    enabled = block == null && readToEnd)
                if (block != null) RunNote(Icons.Outlined.Info, stringResource(R.string.code_run_again_changed), "code.run.again.reason")
            }
            if (state is CodeRunState.Failed) RunNotice(state.problem, record, onOpenMachines)
            if (state == CodeRunState.Lost) RunNotice(null, record, onOpenMachines)
        }
        if (showsTerminal) {
            CodeRunTerminalView(run, Modifier.weight(1f).fillMaxWidth().padding(start = 12.dp, end = 12.dp, bottom = 8.dp))
        }
    }
}

/** A failure's whole sentence (null: the run was lost), with Open Build machines when that is where it's fixed. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun RunNotice(problem: CodeRunProblem?, record: CodeRunRecord, onOpenMachines: () -> Unit) {
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    CodeLeftToRight {
        Column(Modifier.fillMaxWidth().background(colors.surfaceContainer, RoundedCornerShape(SenkoRadius.md)).padding(SenkoSpace.s10),
            verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.Top) {
                Icon(if (problem == null) Icons.AutoMirrored.Outlined.HelpOutline else Icons.Outlined.ErrorOutline, null, Modifier.size(SenkoIconSize.control), tint = colors.primary)
                Spacer(Modifier.width(10.dp))
                Text(problem?.let { CodeRunMessages.message(context, it, record.machine?.name) } ?: stringResource(R.string.code_run_lost),
                    style = MaterialTheme.typography.bodyMedium, color = colors.onSurface,
                    modifier = Modifier.testTag("code.run.notice.${problem?.id ?: "lost"}"))
            }
            if (problem?.opensMachines == true) {
                FlowRow(Modifier.padding(start = 28.dp)) {
                    CodeOutlinedAction(stringResource(R.string.code_run_open_machines), Icons.Outlined.Dns, onOpenMachines, "code.run.openMachines")
                }
            }
        }
    }
}

/**
 * The run's terminal: the shared terminal view over the run's own emulator, unchanged. Output is bytes from the command or
 * the machine, untrusted: drawn here, nowhere else (the run's emulator acts on no host marker; the view opens no link). A
 * tap brings up the keyboard while the command runs; typing goes to the command.
 */
@Composable
fun CodeRunTerminalView(run: CodeRunController, modifier: Modifier = Modifier) {
    val emulator = run.emulator
    val input = rememberTerminalInputController()
    val accepts = run.acceptsInput
    val applicationKeys by remember(emulator) { derivedStateOf { emulator.version.value; emulator.applicationCursorKeys } }
    LaunchedEffect(accepts) { if (!accepts) input.clearFocus() }
    // A hairline edge: in dark mode the terminal's black would otherwise run into the page.
    Box(modifier.clip(RoundedCornerShape(SenkoRadius.md)).background(TerminalPalette.defaultBackground)
        .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SenkoRadius.md)).testTag("code.run.terminal")) {
        TerminalNativeViewCompose(
            emulator = emulator,
            modifier = Modifier.fillMaxSize().padding(8.dp),
            onResize = { columns, rows -> run.resize(columns, rows) },
            onTap = { if (run.acceptsInput) input.requestFocus() },
        )
        if (accepts) TerminalInputView({ bytes -> run.send(bytes) }, applicationKeys, Modifier.size(1.dp), input)
    }
}
