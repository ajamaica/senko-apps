package com.usesenko.app.code.run

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.RadioButtonChecked
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.Smartphone
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.code.ui.CodePrimaryAction
import com.usesenko.app.code.ui.CodeSecondaryAction
import com.usesenko.app.code.ui.CodeSheetField
import com.usesenko.app.ui.components.SenkoSheetScaffold

/**
 * Adds or edits a saved run command: its name, the command line and where it runs. A suggestion opens here filled in;
 * nothing runs from this sheet, Save only stores it (and Delete only removes it): both are one quick write on the caller's
 * thread, so the sheet closing can't cut them short. iOS twin: Code/Run/CodeRunCommandEditor.swift.
 */
@Composable
fun CodeRunCommandEditor(run: CodeRunController, editing: CodeRunEditing, onMachines: () -> Unit, onDone: (com.usesenko.app.code.senko.CodeRunCommand?) -> Unit) {
    val context = LocalContext.current
    val machines by run.machines.collectAsState()
    var label by remember(editing) { mutableStateOf(editing.command.label) }
    var command by remember(editing) { mutableStateOf(editing.command.command) }
    var target by remember(editing) { mutableStateOf(editing.command.target) }
    var problem by remember(editing) { mutableStateOf<CodeRunCommandProblem?>(null) }
    var saveFailed by remember(editing) { mutableStateOf(false) }
    val isNew = editing is CodeRunEditing.New
    fun save() {
        val found = CodeRunCommands.problem(command)
        problem = found
        if (found != null) return
        val saved = editing.command.copy(label = CodeRunCommands.label(label, command), command = command).on(target)
        if (!run.commands.save(saved)) { saveFailed = true; return }
        onDone(saved)
    }
    SenkoSheetScaffold(stringResource(if (isNew) R.string.code_run_editor_new_title else R.string.code_run_editor_edit_title), "code.run.editor.close",
        onDismiss = { onDone(null) },
        footer = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (editing is CodeRunEditing.Edit) {
                    CodeSecondaryAction(stringResource(R.string.code_delete), Icons.Outlined.Delete, {
                        if (run.commands.delete(editing.command.key)) onDone(null) else saveFailed = true
                    }, "code.run.editor.delete")
                }
                CodePrimaryAction(stringResource(R.string.code_machines_save), Icons.Outlined.Check, ::save, "code.run.editor.save")
            }
        }) {
        if (editing is CodeRunEditing.New && editing.needsEdit) {
            RunNote(Icons.Outlined.Edit, stringResource(R.string.code_run_needs_edit), "code.run.editor.needsEdit")
        }
        CodeSheetField(stringResource(R.string.code_name), label, { label = it }, "code.run.editor.label",
            keyboard = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences))
        CommandField(stringResource(R.string.code_run_command), command, { command = it; problem = null })
        problem?.let {
            Text(CodeRunMessages.commandProblem(context, it), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error,
                modifier = Modifier.testTag("code.run.editor.problem"))
        }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.code_run_runs_on), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            TargetRow(stringResource(R.string.code_run_this_device), Icons.Outlined.Smartphone, target == CodeRunTarget.Device, run.localRunsAvailable,
                "code.run.editor.target.device") { target = CodeRunTarget.Device }
            for (machine in machines) {
                val value = CodeRunTarget.Machine(machine.id)
                TargetRow(CodeVisibleText.plain(machine.name), Icons.Outlined.Dns, target == value, true, "code.run.editor.target.${machine.name}") { target = value }
            }
            CodeSecondaryAction(stringResource(R.string.code_run_machines_more), Icons.Outlined.Settings, onMachines, "code.run.editor.machines")
        }
        if (saveFailed) {
            Text(stringResource(R.string.code_run_command_save_failed), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
        }
    }
}

/** The command line: several lines, monospace, left to right, no autocorrect or capitals. */
@Composable
// style: exception (Style composition: composes SenkoField with the command's monospace face and keyboard; draws no control look of its own)
private fun CommandField(label: String, value: String, onChange: (String) -> Unit) {
    CodeLeftToRight {
        SenkoField(label, value, onChange, singleLine = false, minLines = 2, maxLines = 8,
            textStyle = codeValueStyle(MaterialTheme.typography.bodyMedium),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false),
            testTag = "code.run.editor.command")
    }
}

@Composable
private fun TargetRow(title: String, icon: ImageVector, selected: Boolean, enabled: Boolean, tag: String, onSelect: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    CodeLeftToRight {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).alpha(if (enabled) 1f else SenkoOpacity.disabled)
            .background(colors.surfaceContainer, RoundedCornerShape(SenkoRadius.md))
            .selectable(selected, enabled = enabled, role = Role.RadioButton, onClick = onSelect)
            .padding(horizontal = 12.dp).testTag(tag), verticalAlignment = Alignment.CenterVertically) {
            Icon(if (selected) Icons.Outlined.RadioButtonChecked else Icons.Outlined.RadioButtonUnchecked, null, Modifier.size(SenkoIconSize.control),
                tint = if (selected) colors.primary else colors.onSurfaceVariant)
            Spacer(Modifier.width(SenkoSpace.s10))
            Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = colors.onSurface)
            Spacer(Modifier.width(8.dp))
            Text(title, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
