package com.usesenko.app.ui.settings.backup

import com.usesenko.app.ui.components.senkoDisclosure
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.components.SenkoDisclosureChevron
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material.icons.outlined.Backup
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.Stop
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.backup.*
import com.usesenko.app.ui.settings.kit.*
import java.text.SimpleDateFormat
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.theme.SenkoSpace

@Composable
fun BackupAndRestoreScreen(onBack: () -> Unit, onOpenHistoryRecord: (String) -> Unit = {}) {
    val model: BackupViewModel = viewModel()
    LaunchedEffect(model) { model.refreshHistory() }
    val running by model.isRunning.collectAsState()
    var tab by rememberSaveable { mutableStateOf(0) }
    SettingsPage(title = stringResource(R.string.backup_title), onBack = onBack) {
        TabSwitcher(tab, !running) { tab = it }
        if (tab == 0) BackupEditor(model, onOpenHistoryRecord) else RestoreEditor(model)
    }
}

private const val HISTORY_COLLAPSED_COUNT = 3
@Composable
private fun TabSwitcher(tab: Int, enabled: Boolean, onSelect: (Int) -> Unit) {
    val labels = listOf(R.string.backup_tab_backup, R.string.backup_tab_restore)
    SenkoSegmented(
        options = labels.mapIndexed { i, res -> i to stringResource(res) },
        selection = tab,
        onSelect = onSelect,
        enabled = enabled,
        modifier = Modifier.settingsGutter().padding(top = SenkoSpace.s12),
    )
}

@Composable
private fun BackupEditor(model: BackupViewModel, onOpenHistoryRecord: (String) -> Unit) {
    val selected by model.selected.collectAsState()
    val running by model.isRunning.collectAsState()
    val status by model.statusText.collectAsState()
    val error by model.errorText.collectAsState()
    val result by model.lastResult.collectAsState()
    val records by model.historyRecords.collectAsState()
    var destination by rememberSaveable { mutableStateOf(0) }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var allHistory by rememberSaveable { mutableStateOf(false) }
    val drive = "Google Drive"
    val file = stringResource(R.string.backup_selected_file)
    val create = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        if (uri != null) model.startExport(uri, if (destination == 0) drive else file)
    }
    SettingsGroup(header = stringResource(R.string.backup_save_to), footer = stringResource(
        if (destination == 0) R.string.backup_save_to_drive_footer else R.string.backup_save_to_file_footer)) {
        ChoiceRow(drive, destination == 0, { destination = 0 }, icon = Icons.Outlined.Cloud)
        ChoiceRow(stringResource(R.string.backup_history_file), destination == 1, { destination = 1 }, icon = Icons.Outlined.Description)
    }
    SettingsGroup(footer = stringResource(R.string.backup_credentials_excluded)) {
        SettingsItem(title = stringResource(R.string.backup_contents),
            subtitle = pluralStringResource(R.plurals.backup_categories_selected, selected.size, selected.size),
            icon = Icons.Outlined.Inventory2,
            modifier = Modifier.senkoDisclosure(expanded) { expanded = !expanded },
            onClick = { expanded = !expanded }, onClickLabel = stringResource(if (expanded) R.string.hide else R.string.show),
            trailing = { SenkoDisclosureChevron(expanded, size = SenkoIconSize.large) })
        SettingsReveal(expanded, dividerStart = SettingsMetrics.LabelInsetWithIcon) {
            BackupCategory.backupable.forEach { category ->
                SwitchRow(stringResource(categoryNameRes(category)), category in selected,
                    { model.toggleCategory(category, it) }, icon = backupSymbol(category), enabled = !running)
            }
        }
    }
    ActionArea {
        SenkoActionButton(
            stringResource(if (running && model.exportInProgress) R.string.backup_stop_button else R.string.backup_create),
            if (running && model.exportInProgress) Icons.Outlined.Stop else Icons.Outlined.Backup,
            onClick = {
                if (running && model.exportInProgress) model.stopExport()
                else { model.clearError(); model.clearSettledSuccess()
                    create.launch("Senko-${SimpleDateFormat("yyyy-MM-dd-HHmmss", Locale.US).format(Date())}.senkobak") }
            },
            enabled = !running || model.exportInProgress, fillWidth = true, modifier = Modifier.fillMaxWidth(),
        )
        when {
            running -> StatusLine(status ?: stringResource(R.string.backup_preparing))
            error != null -> Text(error!!, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            result != null -> {
                StatusLine(stringResource(if (result!!.allDelivered) R.string.backup_saved else R.string.backup_save_failed))
                if (result!!.skippedFiles > 0) StatusLine(pluralStringResource(R.plurals.backup_skipped_files, result!!.skippedFiles, result!!.skippedFiles))
            }
        }
    }
    if (records.isNotEmpty()) SettingsGroup(header = stringResource(R.string.backup_history), footer = stringResource(R.string.backup_history_footer)) {
        (if (allHistory) records else records.take(HISTORY_COLLAPSED_COUNT)).forEach { record ->
            val (symbol, tint) = statusIcon(record.status)
            val detail = when {
                record.status == BackupHistory.Status.RUNNING -> record.log.lastOrNull()?.message ?: stringResource(R.string.backup_history_running)
                record.errorMessage == BackupViewModel.STOPPED_MARKER -> stringResource(R.string.backup_history_stopped)
                record.errorMessage == BackupHistory.INTERRUPTED_MARKER -> stringResource(R.string.backup_history_interrupted)
                record.status == BackupHistory.Status.FAILED -> record.errorMessage ?: stringResource(R.string.backup_status_failed)
                else -> humanBytes(record.totalBytes) + if (record.destinations.isEmpty()) "" else
                    " · " + stringResource(R.string.backup_history_delivered, record.destinations.count { it.succeeded }, record.destinations.size)
            }
            SettingsItem(formatTimestamp(record.startedAt), subtitle = detail, icon = symbol, iconTint = tint,
                onClick = { onOpenHistoryRecord(record.id) }, showChevron = true)
        }
        if (!allHistory && records.size > HISTORY_COLLAPSED_COUNT) SettingsItem(
            stringResource(R.string.backup_history_show_all, records.size), onClick = { allHistory = true })
    }
}

/**
 * The passphrase typed for an encrypted package. Plain remembered state, never
 * saved instance state: the system must not store it with the activity when
 * the app goes to the background. It is emptied when the restore has
 * [finished] and when the restore tab leaves the screen; a recreated activity
 * starts with an empty field.
 */
@Composable
internal fun rememberRestorePassphrase(finished: Boolean): MutableState<String> {
    val passphrase = remember { mutableStateOf("") }
    LaunchedEffect(finished) { if (finished) passphrase.value = "" }
    DisposableEffect(passphrase) { onDispose { passphrase.value = "" } }
    return passphrase
}

@Composable
private fun RestoreEditor(model: BackupViewModel) {
    val pending by model.pending.collectAsState()
    val report by model.report.collectAsState()
    val selected by model.restoreSelected.collectAsState()
    val running by model.isRunning.collectAsState()
    val progress by model.restoreProgress.collectAsState()
    val status by model.statusText.collectAsState()
    val error by model.errorText.collectAsState()
    var passphrase by rememberRestorePassphrase(finished = report != null)
    // A restore replaces what is older on this phone: it starts only after this question.
    // Not saved: a recreation drops the passphrase, so a kept question could only fail; it is asked again instead.
    var confirmRestore by remember { mutableStateOf(false) }
    if (confirmRestore && pending != null && !running) {
        SenkoDialog(
            title = stringResource(R.string.backup_restore_confirm_title),
            text = stringResource(R.string.backup_restore_footer),
            actions = listOf(
                SenkoDialogAction(stringResource(android.R.string.cancel), Icons.Outlined.Close, onClick = { confirmRestore = false }),
                SenkoDialogAction(stringResource(R.string.backup_restore), Icons.Outlined.CloudDownload, SenkoActionKind.Destructive, onClick = {
                    confirmRestore = false
                    model.startRestore(passphrase.takeIf { it.isNotEmpty() })
                }),
            ),
            onDismiss = { confirmRestore = false },
        )
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) model.loadPackage(uri)
    }
    val loaded = pending
    val completed = report
    when {
        completed != null -> {
            SettingsGroup(header = stringResource(R.string.backup_restore_complete)) {
                BackupValueRow(stringResource(R.string.backup_report_restored), completed.totalImported.toString())
                BackupValueRow(stringResource(R.string.backup_report_updated), completed.totalUpdated.toString())
                BackupValueRow(stringResource(R.string.backup_report_up_to_date), completed.totalSkipped.toString())
                if (completed.totalMissingBlobs > 0) BackupValueRow(stringResource(R.string.backup_report_missing_files), completed.totalMissingBlobs.toString())
            }
            val issues = completed.warnings.toMutableList()
            for (category in completed.categories) {
                val label = categoryLabel(category.category)
                category.failed?.let { issues += stringResource(R.string.backup_report_failed, label, it) }
                if (category.sizeSkippedInPackage > 0) issues += stringResource(R.string.backup_report_size_skipped, label, category.sizeSkippedInPackage)
                if (category.notDownloadedInPackage > 0) issues += stringResource(R.string.backup_report_not_downloaded, label, category.notDownloadedInPackage)
                if (category.missingBlobs > 0) issues += stringResource(R.string.backup_report_missing_from_package, label, category.missingBlobs)
                if (category.unreadable > 0) issues += stringResource(R.string.backup_report_unreadable, label, category.unreadable)
                if (category.refused > 0) issues += stringResource(R.string.backup_report_env_vars_not_restored, label, category.refused)
                if (category.addedNames.isNotEmpty()) {
                    // Names only: a backup can add credentials the device did not have, and the user should see which.
                    val separator = stringResource(R.string.sheets_list_separator)
                    val more = stringResource(R.string.deck_ask_chip_more)
                    val names = BackupReportLines.names(category.addedNames, separator) { list, count -> String.format(more, list, count) }
                    issues += stringResource(R.string.backup_report_env_vars_added, names)
                }
            }
            if (issues.isNotEmpty()) SettingsGroup(header = stringResource(R.string.backup_report_issues)) {
                SettingsBlock(spacing = 4.dp) {
                    issues.forEach { Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall) }
                }
            }
            val providers = completed.categories.filter { it.category == BackupCategory.PROVIDERS.key }
            val restoredCredentials = providers.sumOf { it.credentialsRestored }
            val keptCredentials = providers.sumOf { it.credentialsKept }
            when {
                restoredCredentials > 0 -> SettingsPageText(stringResource(R.string.backup_creds_restored, restoredCredentials))
                keptCredentials > 0 -> SettingsPageText(stringResource(R.string.backup_creds_kept))
                providers.any { it.imported > 0 || it.updated > 0 } -> SettingsPageText(stringResource(R.string.backup_creds_none))
            }
            ActionArea { SenkoActionButton(stringResource(R.string.backup_done), Icons.Outlined.Check, model::dismissReport, fillWidth = true, modifier = Modifier.fillMaxWidth()) }
        }
        loaded == null -> {
            SettingsGroup(header = stringResource(R.string.backup_restore_from), footer = stringResource(R.string.backup_restore_from_footer)) {
                RestoreSourceRow(Icons.Outlined.Cloud, "Google Drive", !running, { picker.launch(arrayOf("*/*")) })
                RestoreSourceRow(Icons.Outlined.Description, stringResource(R.string.backup_history_file), !running, { picker.launch(arrayOf("*/*")) })
            }
            SettingsPageText(stringResource(R.string.backup_restore_drive_hint))
            if (running) ActionArea { StatusLine(status ?: stringResource(R.string.backup_reading)) }
        }
        else -> {
            val manifest = loaded.manifest
            SettingsGroup(header = stringResource(R.string.backup_section_backup)) {
                manifest.snapshotAt?.let { BackupValueRow(stringResource(R.string.backup_info_snapshot), it) }
                BackupValueRow(stringResource(R.string.backup_info_created), manifest.createdAt)
                BackupValueRow(stringResource(R.string.backup_info_from), "${manifest.deviceName} · ${manifest.app.platform} ${manifest.app.version}")
                BackupValueRow(stringResource(R.string.backup_info_encrypted), stringResource(if (manifest.encryption != null) R.string.backup_yes else R.string.backup_no))
            }
            SettingsGroup(header = stringResource(R.string.backup_section_restore), footer = stringResource(R.string.backup_restore_footer)) {
                BackupCategory.entries.filter { it in loaded.availableCategories }.forEach { category ->
                    SwitchRow(stringResource(categoryNameRes(category)), category in selected,
                        { model.toggleRestoreCategory(category, it) }, icon = backupSymbol(category),
                        subtitle = manifest.categories[category.key]?.let { categorySummary(category, it) }, enabled = !running)
                }
            }
            if (manifest.encryption != null) SettingsGroup(footer = stringResource(R.string.backup_restore_passphrase_footer)) {
                // A password keyboard: nothing of the passphrase is corrected, suggested or learnt.
                TextFieldRow(passphrase, { passphrase = it }, stringResource(R.string.backup_passphrase),
                    enabled = !running, keyboardOptions = SecretFieldKeyboard, visualTransformation = PasswordVisualTransformation())
            }
            ActionArea {
                val count = progress
                SenkoActionButton(
                    if (!running) stringResource(R.string.backup_restore)
                    else if (count == null) stringResource(R.string.backup_restoring)
                    else if (count.total != null) stringResource(R.string.backup_restoring_counted, categoryLabel(count.categoryKey), count.done, count.total!!)
                    else stringResource(R.string.backup_restoring_running, categoryLabel(count.categoryKey), count.done),
                    Icons.Outlined.CloudDownload,
                    onClick = { if (model.restoreCanStart(passphrase.takeIf { it.isNotEmpty() })) confirmRestore = true },
                    loading = running, fillWidth = true, modifier = Modifier.fillMaxWidth(),
                )
                status?.let { Text(it, Modifier.fillMaxWidth(), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center) }
                SenkoActionButton(stringResource(R.string.backup_choose_different), Icons.Outlined.FolderOpen, { model.cancelRestore(); passphrase = "" },
                    kind = SenkoActionKind.Secondary, enabled = !running, fillWidth = true, modifier = Modifier.fillMaxWidth())
            }
        }
    }
    error?.let { message -> ActionArea(centered = true) {
        Text(message, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
    } }
}

@Composable
internal fun RestoreSourceRow(icon: ImageVector, label: String, enabled: Boolean, onClick: () -> Unit, subtitle: String? = null) {
    SettingsItem(title = label, subtitle = subtitle, icon = icon, titleColor = MaterialTheme.colorScheme.primary, enabled = enabled, onClick = onClick)
}

@Composable
private fun StatusLine(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
}

@Composable
private fun ActionArea(centered: Boolean = false, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.settingsGutter().fillMaxWidth().padding(top = 24.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
        horizontalAlignment = if (centered) Alignment.CenterHorizontally else Alignment.Start,
        content = content)
}

@Composable
private fun categorySummary(category: BackupCategory, stat: BackupManifest.CategoryStat): String {
    val bytes = humanBytes(stat.bytes)
    return when (category) {
        BackupCategory.CHATS -> stringResource(R.string.backup_count_chats, stat.messages ?: stat.entries, stat.files ?: 0, bytes)
        BackupCategory.SKILLS -> stringResource(R.string.backup_count_skills, stat.entries, stat.files ?: 0, bytes)
        BackupCategory.MCP_SERVERS -> stringResource(R.string.backup_count_servers, stat.entries, bytes)
        BackupCategory.PROVIDERS -> if (stat.thinkingRules != null) stringResource(R.string.backup_count_providers_rules, stat.entries, stat.thinkingRules!!, bytes) else stringResource(R.string.backup_count_providers, stat.entries, bytes)
        else -> stringResource(R.string.backup_count_items, stat.entries, bytes)
    }
}

private fun backupSymbol(category: BackupCategory): ImageVector = when (category) {
    BackupCategory.CHATS -> Icons.Outlined.Forum
    BackupCategory.SHARED_FILES -> Icons.Outlined.Description
    BackupCategory.SKILLS -> Icons.Outlined.Extension
    BackupCategory.MEMORY -> Icons.Outlined.Psychology
    BackupCategory.PROVIDERS -> Icons.Outlined.Link
    BackupCategory.MCP_SERVERS -> Icons.Outlined.Layers
    BackupCategory.ENVIRONMENT_VARIABLES -> Icons.Outlined.Terminal
    BackupCategory.VOICE_CORRECTIONS -> Icons.Outlined.RecordVoiceOver
}
@Composable
internal fun categoryLabel(key: String): String = BackupCategory.fromKey(key)?.let { stringResource(categoryNameRes(it)) } ?: key
/** The name of a backup category. No fallback: a new category must get its own entry here. */
internal fun categoryNameRes(cat: BackupCategory): Int = when (cat) {
    BackupCategory.CHATS -> R.string.backup_category_chats
    BackupCategory.SHARED_FILES -> R.string.backup_category_shared_files
    BackupCategory.SKILLS -> R.string.backup_category_skills
    BackupCategory.MEMORY -> R.string.backup_category_memory
    BackupCategory.PROVIDERS -> R.string.backup_category_providers
    BackupCategory.MCP_SERVERS -> R.string.backup_category_mcp
    BackupCategory.ENVIRONMENT_VARIABLES -> R.string.backup_category_env_vars
    BackupCategory.VOICE_CORRECTIONS -> R.string.backup_category_voice
}
internal fun formatTimestamp(millis: Long): String = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(millis))
internal fun humanBytes(bytes: Long): String = when {
    bytes < 1000 -> "$bytes B"
    bytes < 1_000_000 -> String.format(Locale.getDefault(), "%.0f KB", bytes / 1000.0)
    bytes < 1_000_000_000 -> String.format(Locale.getDefault(), "%.1f MB", bytes / 1_000_000.0)
    else -> String.format(Locale.getDefault(), "%.1f GB", bytes / 1_000_000_000.0)
}
const val MAX_FILE_UNLIMITED = 0
