package com.usesenko.app.ui.settings

import androidx.activity.compose.BackHandler
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderOff
import androidx.compose.material.icons.outlined.FolderShared
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.data.normalizedMountName
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.TextFieldRow
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize

/**
 * One mounted folder. Mirrors iOS MountDetailView (external case): rename,
 * the user lock on writes, Browse files and Disconnect (confirmed).
 *
 * Save is enabled only when something changed and a changed name is valid.
 */
@Composable
fun MountDetailScreen(store: MountedFoldersStore, mountId: String, onBack: () -> Unit, onBrowseFiles: () -> Unit) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val entries by store.entries.collectAsState()
    val entry = entries.firstOrNull { it.id == mountId }
    var busy by remember(mountId) { mutableStateOf(false) }
    var disconnectInProgress by remember(mountId) { mutableStateOf(false) }
    var hasLeft by remember(mountId) { mutableStateOf(false) }
    fun leaveOnce() {
        if (!hasLeft) {
            hasLeft = true
            onBack()
        }
    }

    // Keep both Save mutations and their callbacks alive, as well as removal.
    BackHandler(enabled = busy || disconnectInProgress) {}

    if (entry == null) {
        // Unknown id, or removed elsewhere. The page's own save or disconnect leaves by itself when done.
        LaunchedEffect(mountId, busy, disconnectInProgress) {
            if (!busy && !disconnectInProgress) leaveOnce()
        }
        return
    }

    // Drafts start from the stored folder once per id; later store changes do not overwrite typing.
    var nameText by remember(entry.id) { mutableStateOf(entry.name) }
    var allowWrite by remember(entry.id) { mutableStateOf(entry.userAllowWrite) }
    var showUnmountConfirm by remember(entry.id) { mutableStateOf(false) }
    var error by remember(entry.id) { mutableStateOf<String?>(null) }
    val normalized = normalizedMountName(nameText)
    val nameChanged = normalized != entry.name
    val duplicate = normalized != null && entries.any { it.id != entry.id && it.name.equals(normalized, true) }
    val invalid = normalized == null
    val allowWriteChanged = allowWrite != entry.userAllowWrite
    val canSave = !busy && (nameChanged || allowWriteChanged) && !invalid && !duplicate
    val hint = when {
        duplicate -> stringResource(R.string.mount_name_taken)
        invalid -> stringResource(R.string.mount_detail_name_invalid)
        normalized != nameText -> stringResource(R.string.mount_name_normalized, normalized)
        else -> stringResource(R.string.mount_add_name_hint)
    }

    SettingsPage(
        title = stringResource(R.string.mount_detail_title),
        onBack = { if (!busy && !disconnectInProgress) leaveOnce() },
        actions = {
            SenkoActionButton(stringResource(R.string.save), Icons.Outlined.Check, onClick = {
                    if (!busy) {
                        busy = true
                        error = null
                        scope.launch {
                            try {
                                val current = store.entries.value.firstOrNull { it.id == mountId }
                                if (current != null && saveFolderDraft(current, nameText, allowWrite,
                                        store::rename, store::setUserAllowWrite)) leaveOnce()
                                else error = context.getString(R.string.mount_save_failed)
                            } catch (cancelled: CancellationException) {
                                throw cancelled
                            } catch (_: Exception) {
                                error = context.getString(R.string.mount_save_failed)
                            } finally {
                                busy = false
                            }
                        }
                    }
                }, size = SenkoActionSize.Compact, enabled = canSave)
        },
    ) {
        SettingsGroup { MountHeaderRow(entry) }

        SettingsGroup {
            TextFieldRow(
                value = nameText,
                onValueChange = { nameText = it },
                label = stringResource(R.string.mount_add_name_label),
                isError = invalid || duplicate,
                supportingText = error ?: hint,
                enabled = !busy,
            )
        }

        SettingsGroup {
            SwitchRow(
                title = stringResource(R.string.mount_add_allow_writes),
                subtitle = stringResource(R.string.mount_add_allow_writes_desc),
                checked = allowWrite,
                onCheckedChange = { allowWrite = it },
                enabled = !busy && entry.isWritable,
            )
        }

        SettingsGroup {
            NavigationRow(
                icon = Icons.Outlined.Folder,
                title = stringResource(R.string.mount_detail_browse_files),
                onClick = onBrowseFiles,
                enabled = !busy && entry.resolvedHostPath != null,
            )
        }

        SettingsGroup {
            DestructiveRow(
                icon = Icons.Outlined.FolderOff,
                title = stringResource(R.string.mount_unmount_confirm),
                onClick = { if (!busy) showUnmountConfirm = true },
                enabled = !busy,
            )
        }
    }

    if (showUnmountConfirm) {
        SenkoDialog(
            title = stringResource(R.string.mount_unmount_title),
            text = stringResource(R.string.mount_unmount_message),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { showUnmountConfirm = false }),
                SenkoDialogAction(stringResource(R.string.mount_unmount_confirm), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    showUnmountConfirm = false
                    if (!disconnectInProgress) {
                        // Stay latched until disposal, including the exit transition.
                        disconnectInProgress = true
                        busy = true
                        scope.launch {
                            store.remove(entry.id)
                            leaveOnce()
                        }
                    }
                }),
            ),
            onDismiss = { showUnmountConfirm = false },
        )
    }
}

/** Name, linux mount path and source path of the mount. */
@Composable
private fun MountHeaderRow(entry: MountedFoldersStore.Entry) {
    SettingsItem(
        userContent = true,
        leading = { FolderHeaderIcon(Icons.Outlined.FolderShared) },
        title = entry.name,
        subtitle = mountSubtitle(entry),
    )
}
