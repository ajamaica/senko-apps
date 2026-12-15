package com.usesenko.app.ui.sandbox

import android.text.format.Formatter
import java.text.DateFormat
import java.util.Date
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Archive
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Restore
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.SettingsBlock
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.noSettingsDivider
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoProgressBar
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * The Senko environment: install state and size, download mirrors, install, reset and
 * restore with their progress and result, and a short explanation.
 */
@Composable
fun RootfsManagementScreen(
    onBack: () -> Unit,
    onBrowseFiles: () -> Unit,
    onMirrorCategoryClick: (MirrorCategory) -> Unit = {},
    viewModel: RootfsManagementViewModel = viewModel(),
) {
    val context = LocalContext.current
    val state by viewModel.uiState.collectAsState()

    // Re-read the install state every time the page is entered, including on return from a mirror page.
    LaunchedEffect(Unit) { viewModel.refresh(context) }

    RootfsManagementContent(
        state = state,
        onBack = onBack,
        onMirrorCategoryClick = onMirrorCategoryClick,
        onInstall = { viewModel.install(context) },
        onReset = { keepUserData -> viewModel.resetRootfs(context, keepUserData) },
        onRestore = { viewModel.restoreBackup(context) },
    )
}

/** What a row of the actions group does. Only an install starts without a question first. */
internal enum class RootfsAction(val asksFirst: Boolean) {
    Install(asksFirst = false),
    Reset(asksFirst = true),
    ResetWithBackup(asksFirst = true),
    Restore(asksFirst = true),
}

/** The page for a given state. It owns only which question is open; every action goes to the caller. */
@Composable
internal fun RootfsManagementContent(
    state: RootfsManagementUiState,
    onBack: () -> Unit,
    onMirrorCategoryClick: (MirrorCategory) -> Unit,
    onInstall: () -> Unit,
    onReset: (keepUserData: Boolean) -> Unit,
    onRestore: () -> Unit,
) {
    // The action whose question is open. Saved state, so the question is still there after the
    // activity was recreated; it holds the action and nothing else.
    var asking by rememberSaveable { mutableStateOf<RootfsAction?>(null) }
    val perform: (RootfsAction) -> Unit = { action ->
        when (action) {
            RootfsAction.Install -> onInstall()
            RootfsAction.Reset -> onReset(false)
            RootfsAction.ResetWithBackup -> onReset(true)
            RootfsAction.Restore -> onRestore()
        }
    }
    val request: (RootfsAction) -> Unit = { action -> if (action.asksFirst) asking = action else perform(action) }

    SettingsPage(title = stringResource(R.string.rootfs_management_title), onBack = onBack) {
        StatusGroup(state, onMirrorCategoryClick)
        ActionsGroup(
            state = state,
            onInstall = { request(RootfsAction.Install) },
            onReset = { request(RootfsAction.Reset) },
            onResetWithBackup = { request(RootfsAction.ResetWithBackup) },
            onRestore = { request(RootfsAction.Restore) },
        )
        OutcomeGroups(state)
        AboutGroup()
    }

    // A Restore question can come back from saved state after the process died. Until the new page
    // has looked on disk nothing is known, so it waits; once it has looked and found no backup the
    // question has nothing behind it and is dropped.
    val unbacked = asking == RootfsAction.Restore && !state.hasBackup
    if (unbacked && state.backupChecked) SideEffect { asking = null }

    asking?.takeUnless { unbacked }?.let { action ->
        RootfsQuestion(
            action = action,
            backupSavedAt = state.backupSavedAt,
            onConfirm = {
                asking = null
                perform(action)
            },
            onDismiss = { asking = null },
        )
    }
}

@Composable
private fun StatusGroup(state: RootfsManagementUiState, onMirrorCategoryClick: (MirrorCategory) -> Unit) {
    val context = LocalContext.current
    SettingsGroup(header = stringResource(R.string.rootfs_status_section)) {
        SettingsItem(
            title = stringResource(R.string.rootfs_installed_label),
            trailing = { InstalledIndicator(state.isInstalled) },
        )
        if (state.isInstalled) {
            SettingsItem(
                title = stringResource(R.string.rootfs_size_label),
                trailing = {
                    if (state.rootfsSize > 0) {
                        Text(
                            text = Formatter.formatFileSize(context, state.rootfsSize),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    } else {
                        // Not measured yet.
                        SenkoSpinner(size = SenkoControl.Spinner.small)
                    }
                },
            )
        }
    }
    if (state.isInstalled) {
        SettingsGroup(header = stringResource(R.string.rootfs_mirrors_section)) {
            // The mirror rows draw their own dividers; host them as one child.
            Column { MirrorsSectionView(onNavigate = onMirrorCategoryClick) }
        }
    }
}

@Composable
private fun ActionsGroup(
    state: RootfsManagementUiState,
    onInstall: () -> Unit,
    onReset: () -> Unit,
    onResetWithBackup: () -> Unit,
    onRestore: () -> Unit,
) {
    val idle = !state.isProcessing
    SettingsGroup(header = stringResource(R.string.rootfs_actions_section)) {
        if (!state.isInstalled) {
            SettingsItem(
                title = stringResource(R.string.rootfs_install_label),
                icon = Icons.Filled.Download,
                enabled = idle,
                onClick = onInstall,
            )
        }
        // Reset stays available when the environment is broken, so a failed
        // install or upgrade always has a way out.
        DestructiveRow(
            title = stringResource(R.string.rootfs_reset_label),
            subtitle = stringResource(R.string.rootfs_reset_description),
            icon = Icons.Filled.Refresh,
            enabled = idle,
            onClick = onReset,
        )
        if (state.isInstalled) {
            SettingsItem(
                title = stringResource(R.string.rootfs_reset_backup_label),
                subtitle = stringResource(R.string.rootfs_reset_backup_description),
                icon = Icons.Filled.Archive,
                enabled = idle,
                onClick = onResetWithBackup,
            )
        }
        if (state.hasBackup) {
            SettingsItem(
                title = stringResource(R.string.rootfs_restore_label),
                subtitle = stringResource(R.string.rootfs_restore_description),
                icon = Icons.Filled.Restore,
                enabled = idle && state.isInstalled,
                onClick = onRestore,
            )
        }
    }
}

@Composable
private fun OutcomeGroups(state: RootfsManagementUiState) {
    val colors = MaterialTheme.colorScheme
    if (state.isProcessing) {
        SettingsGroup(header = stringResource(R.string.rootfs_progress_section)) {
            ProgressRow(message = state.statusMessage, progress = state.installProgress)
        }
    }
    state.resultMessage?.let { message ->
        SettingsGroup(header = stringResource(R.string.rootfs_result_section)) {
            SettingsBlock {
                // Success reads as body text with a check; the copper accent alone looked like an error.
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(
                        imageVector = if (state.lastOperationSuccess) Icons.Filled.CheckCircle else Icons.Filled.Cancel,
                        contentDescription = null,
                        tint = if (state.lastOperationSuccess) colors.primary else colors.error,
                        modifier = Modifier.size(SenkoIconSize.control),
                    )
                    Spacer(Modifier.width(10.dp))
                    Text(
                        text = message,
                        style = MaterialTheme.typography.bodyMedium,
                        color = if (state.lastOperationSuccess) colors.onSurface else colors.error,
                    )
                }
            }
        }
    }
}

@Composable
private fun AboutGroup() {
    val secondary = MaterialTheme.colorScheme.onSurfaceVariant
    SettingsGroup(header = stringResource(R.string.rootfs_info_section)) {
        SettingsBlock(spacing = 4.dp) {
            Text(text = stringResource(R.string.rootfs_about_title), style = MaterialTheme.typography.titleSmall)
            Text(
                text = stringResource(R.string.rootfs_about_description),
                style = MaterialTheme.typography.bodySmall,
                color = secondary,
            )
            Text(
                text = stringResource(R.string.rootfs_about_operations_list),
                style = MaterialTheme.typography.bodySmall,
                color = secondary,
            )
        }
    }
}

/**
 * The question before a reset or a restore. All three replace what is in the environment now
 * (a restore writes the saved /root over the current one), so each confirms as destructive.
 */
@Composable
private fun RootfsQuestion(action: RootfsAction, backupSavedAt: Long, onConfirm: () -> Unit, onDismiss: () -> Unit) {
    val (title, message, confirm) = when (action) {
        RootfsAction.Install -> return
        RootfsAction.Reset -> Triple(
            R.string.rootfs_reset_confirm_title,
            R.string.rootfs_reset_confirm_message,
            R.string.rootfs_reset_confirm_button,
        )
        RootfsAction.ResetWithBackup -> Triple(
            R.string.rootfs_reset_backup_confirm_title,
            R.string.rootfs_reset_backup_confirm_message,
            R.string.rootfs_reset_backup_confirm_button,
        )
        RootfsAction.Restore -> Triple(
            R.string.rootfs_restore_confirm_title,
            R.string.rootfs_restore_confirm_message,
            R.string.backup_tab_restore,
        )
    }
    SenkoDialog(
        title = stringResource(title),
        text = if (action == RootfsAction.Restore) stringResource(message, savedAtText(backupSavedAt)) else stringResource(message),
        // The restore question names the backup by its date: after a later reset that kept nothing
        // it is not the last reset's. The other two messages take no argument.
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(confirm), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = onConfirm),
        ),
        onDismiss = onDismiss,
    )
}

/** A backup's date and time the way the device writes them. */
private fun savedAtText(millis: Long): String =
    DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(millis))

/** Ember check when installed, error cross when not. Announced by the row title. */
@Composable
private fun InstalledIndicator(installed: Boolean) {
    Icon(
        if (installed) Icons.Filled.CheckCircle else Icons.Filled.Cancel,
        contentDescription = null,
        tint = if (installed) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.error,
    )
}

/** The running operation: a spinner, its status line and, when known, a progress bar. */
@Composable
private fun ProgressRow(message: String, progress: Float?) {
    SettingsItem(
        title = message,
        leading = { SenkoSpinner() },
    )
    if (progress != null) {
        SettingsBlock(modifier = Modifier.noSettingsDivider()) {
            SenkoProgressBar(progress = { progress })
        }
    }
}
