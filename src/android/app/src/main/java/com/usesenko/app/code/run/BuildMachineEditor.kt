package com.usesenko.app.code.run

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.WarningAmber
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.senko.cards.CodeLeftToRight
import com.usesenko.app.code.senko.cards.CodeVisibleText
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.direction.leftToRight
import com.usesenko.app.ui.direction.withContentDirection
import java.util.UUID
import kotlinx.coroutines.launch

/**
 * A build machine's page in Settings › Build machines: its fields with the rules' messages, the mirror warning, and, once
 * saved, this device's public key with Copy, Test connection with its result, Forget saved key and Delete. There is no
 * password field: the device key is the only credential. A test's host-key question opens [BuildMachineHostKeySheet].
 * Test connection waits until the page's changes are saved, so what is tested is what is stored. [id] null: a new
 * machine. iOS twin: Code/Run/BuildMachineEditor.swift.
 */
@Composable
fun BuildMachineEditor(model: BuildMachinesModel, id: UUID?, onBack: () -> Unit, onSaved: (UUID) -> Unit) {
    val machines by model.store.machines.collectAsState()
    val stored = id?.let { wanted -> machines.firstOrNull { it.id == wanted } }
    val start = remember(id) { stored ?: BuildMachine() }
    var name by rememberSaveable(id) { mutableStateOf(start.name) }
    var host by rememberSaveable(id) { mutableStateOf(start.host) }
    var port by rememberSaveable(id) { mutableStateOf(start.port.toString()) }
    var user by rememberSaveable(id) { mutableStateOf(start.user) }
    var workFolder by rememberSaveable(id) { mutableStateOf(start.workFolder) }
    var issues by remember(id) { mutableStateOf(emptyList<BuildMachineIssue>()) }
    var saveProblem by remember(id) { mutableStateOf<Int?>(null) }
    var confirmDelete by remember(id) { mutableStateOf(false) }
    var deleteFailed by remember(id) { mutableStateOf(false) }
    // A delete in flight: Delete stays off until it answered (a second tap never starts a second delete).
    var deleting by remember(id) { mutableStateOf(false) }
    val testing by model.testing.collectAsState()
    val checks by model.checks.collectAsState()
    val notes by model.notes.collectAsState()
    val prompt by model.prompt.collectAsState()
    val scope = rememberCoroutineScope()

    val edited = start.copy(name = name.trim(), host = host.trim(), port = port.trim().toIntOrNull() ?: 0, user = user.trim(),
        workFolder = workFolder.trim())
    val saved = stored != null
    val changed = stored != edited
    val isTesting = stored != null && stored.id in testing

    fun save() {
        try {
            model.save(edited)
            issues = emptyList()
            saveProblem = null
            if (!saved) onSaved(edited.id)
        } catch (refused: BuildMachineStore.Failure.Invalid) {
            issues = refused.issues
            saveProblem = null
        } catch (_: BuildMachineStore.Failure.TooMany) {
            saveProblem = R.string.code_machines_too_many
        } catch (_: BuildMachineStore.Failure) {
            saveProblem = R.string.code_machines_save_failed
        }
    }

    val title = if (saved) CodeVisibleText.plain(stored!!.name) else stringResource(R.string.code_machines_new)
    SettingsPage(title = title, onBack = onBack, modifier = Modifier.testTag("code.machines.editor")) {
        SettingsGroup(header = stringResource(R.string.code_machines_machine)) {
            Field(name, { name = it }, stringResource(R.string.code_name), stringResource(R.string.code_machines_name_hint), "name",
                issues, listOf(BuildMachineIssue.EMPTY_NAME, BuildMachineIssue.BAD_NAME), technical = false)
            Field(host, { host = it }, stringResource(R.string.code_machines_address), stringResource(R.string.code_machines_host_hint), "host",
                issues, listOf(BuildMachineIssue.BAD_HOST), keyboard = KeyboardType.Uri)
            Field(port, { port = it.filter(Char::isDigit).take(5) }, stringResource(R.string.code_machines_port), null, "port",
                issues, listOf(BuildMachineIssue.BAD_PORT), keyboard = KeyboardType.Number)
            Field(user, { user = it }, stringResource(R.string.code_machines_user), stringResource(R.string.code_machines_user_hint), "user",
                issues, listOf(BuildMachineIssue.EMPTY_USER, BuildMachineIssue.BAD_USER))
            Field(workFolder, { workFolder = it }, stringResource(R.string.code_machines_work_folder), BuildMachine.DEFAULT_WORK_FOLDER, "workFolder",
                issues, listOf(BuildMachineIssue.WORK_FOLDER_UNSAFE))
            SettingsBlock {
                MirrorWarning(edited)
                SenkoActionButton(stringResource(if (saved) R.string.code_machines_save_changes else R.string.code_machines_save), Icons.Outlined.Check,
                    ::save, enabled = changed, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("code.machines.save"))
                saveProblem?.let {
                    Text(stringResource(it), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.testTag("code.machines.saveProblem"))
                }
            }
        }
        if (stored != null) {
            SettingsGroup(header = stringResource(R.string.code_machines_device_key)) {
                SettingsBlock { BuildMachineKeyView(model, stored.user) }
            }
            SettingsGroup(header = stringResource(R.string.code_machines_connection),
                footer = if (changed) stringResource(R.string.code_machines_save_to_test) else null) {
                SettingsBlock {
                    SenkoActionButton(stringResource(if (isTesting) R.string.code_machines_testing else R.string.code_machines_test), Icons.Outlined.Bolt,
                        { scope.launch { model.test(stored.id) } }, kind = SenkoActionKind.Secondary, enabled = !isTesting && !changed,
                        loading = isTesting, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("code.machines.test"))
                    BuildMachineResult(checks[stored.id], notes[stored.id], stored.user)
                }
            }
            SettingsGroup(footer = stringResource(R.string.code_machines_forget_footer)) {
                SettingsBlock {
                    SenkoActionButton(stringResource(R.string.code_machines_forget), Icons.Outlined.Delete, { scope.launch { model.forgetKey(stored.id) } },
                        kind = SenkoActionKind.Secondary, enabled = !isTesting, fillWidth = true,
                        modifier = Modifier.fillMaxWidth().testTag("code.machines.forgetKey"))
                    SenkoActionButton(stringResource(R.string.code_machines_delete), Icons.Outlined.Delete, { confirmDelete = true },
                        kind = SenkoActionKind.Destructive, enabled = !isTesting && !deleting, fillWidth = true,
                        modifier = Modifier.fillMaxWidth().testTag("code.machines.delete"))
                    if (deleteFailed) {
                        Text(stringResource(R.string.code_machines_delete_failed), style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error, modifier = Modifier.testTag("code.machines.deleteProblem"))
                    }
                }
            }
        }
    }

    // The prompt for this machine only (another page's question isn't shown here).
    prompt?.takeIf { stored != null && it.machine == stored.id }?.let { question ->
        BuildMachineHostKeySheet(question, model, scope)
    }
    if (confirmDelete && stored != null) {
        SenkoDialog(stringResource(R.string.code_machines_delete_title), stringResource(R.string.code_machines_delete_message), listOf(
            SenkoDialogAction(stringResource(R.string.code_cancel), Icons.Outlined.Close, tag = "code.machines.delete.cancel") { confirmDelete = false },
            SenkoDialogAction(stringResource(R.string.code_machines_delete), Icons.Outlined.Delete, SenkoActionKind.Destructive,
                tag = "code.machines.delete.confirm") {
                confirmDelete = false
                // The delete (entry and pinned key) runs in the model's own scope; this page goes back only once it is
                // done, or says it couldn't.
                deleting = true
                scope.launch {
                    try { if (model.delete(stored.id)) onBack() else deleteFailed = true } finally { deleting = false }
                }
            },
        ), onDismiss = { confirmDelete = false })
    }
}

/** One field with the rule messages of [fieldIssues] that [issues] holds under it. Addresses, users and paths type left to right. */
@Composable
// style: exception (Style composition: composes SenkoField and its rule messages; draws no control look of its own)
private fun Field(value: String, onChange: (String) -> Unit, label: String, placeholder: String?, id: String,
                  issues: List<BuildMachineIssue>, fieldIssues: List<BuildMachineIssue>, technical: Boolean = true,
                  keyboard: KeyboardType = KeyboardType.Ascii) {
    val shown = fieldIssues.filter { it in issues }
    Column {
        // As the Settings kit's field row: technical values monospaced and left to right, prose in its own direction.
        SenkoField(
            label = label, value = value, onValueChange = onChange, placeholder = placeholder.orEmpty(), isError = shown.isNotEmpty(),
            textStyle = if (technical) MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace).leftToRight()
                else MaterialTheme.typography.bodyLarge.withContentDirection(),
            keyboardOptions = KeyboardOptions(
                capitalization = if (technical) KeyboardCapitalization.None else KeyboardCapitalization.Words,
                autoCorrectEnabled = !technical, keyboardType = if (technical) keyboard else KeyboardType.Text),
            modifier = Modifier.testTag("code.machines.field.$id")
                .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = SenkoSpace.s10),
        )
        for (issue in shown) {
            Row(Modifier.fillMaxWidth().padding(start = SenkoSpace.s20, end = SenkoSpace.s20, bottom = SenkoSpace.s8)
                .testTag("code.machines.issue.${issue.wire}").semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.Top) {
                Icon(Icons.Outlined.ErrorOutline, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.error)
                Spacer(Modifier.width(SenkoSpace.s6))
                Text(stringResource(issue.message), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)
            }
        }
    }
}

/** What a run does to the work folder, and that runs use the project's code with the machine's account (reconcile §5.2). */
@Composable
private fun MirrorWarning(edited: BuildMachine) {
    val folder = edited.workFolder.ifEmpty { BuildMachine.DEFAULT_WORK_FOLDER }.let { if (it.endsWith("/")) it.dropLast(1) else it }
    val user = if (edited.user.isEmpty()) stringResource(R.string.code_machines_this_account) else CodeVisibleText.plain(edited.user)
    val text = stringResource(R.string.code_machines_mirror_warning, CodeVisibleText.plain(folder)) + " " +
        stringResource(R.string.code_machines_runs_warning, user)
    Notice(Icons.Outlined.WarningAmber, text, MaterialTheme.colorScheme.primary, "code.machines.mirrorWarning")
}

/** The last test's result: Connected with the machine's `uname` line and work folder (its text, plain), or why it didn't connect. */
@Composable
private fun BuildMachineResult(check: BuildMachineCheck?, note: BuildMachineNote?, user: String) {
    if (note == BuildMachineNote.KEY_FORGOTTEN) {
        Notice(Icons.Outlined.Delete, stringResource(R.string.code_machines_key_forgotten), MaterialTheme.colorScheme.onSurfaceVariant,
            "code.machines.note.keyForgotten")
        return
    }
    when (check) {
        null -> Unit
        is BuildMachineCheck.Connected -> Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(Modifier.testTag("code.machines.result").semantics(mergeDescendants = true) {}, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Outlined.CheckCircle, null, Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.onSurface)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.code_connected), style = MaterialTheme.typography.titleSmall)
            }
            CodeLeftToRight {
                Text(CodeVisibleText.plain(check.uname), style = codeValueStyle(MaterialTheme.typography.bodySmall),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.testTag("code.machines.uname"))
            }
            CodeLeftToRight {
                Text(stringResource(R.string.code_machines_work_folder_value, CodeVisibleText.plain(check.workFolder)),
                    style = codeValueStyle(MaterialTheme.typography.bodySmall), color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.testTag("code.machines.workFolder"))
            }
        }
        is BuildMachineCheck.HostKeyUnknown -> Failure(stringResource(R.string.code_machines_not_trusted))
        is BuildMachineCheck.HostKeyChanged -> Failure(stringResource(R.string.code_machines_key_changed_short))
        is BuildMachineCheck.Failed -> Failure(check.problem.message(user))
    }
}

@Composable
private fun Failure(text: String) = Notice(Icons.Outlined.WarningAmber, text, MaterialTheme.colorScheme.error, "code.machines.failure")
