package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconButton
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderShared
import androidx.compose.material.icons.outlined.LinkOff
import androidx.compose.material.icons.outlined.Warning
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import com.usesenko.app.R
import com.usesenko.app.data.normalizedMountName
import com.usesenko.app.data.MountedFoldersStore
import com.usesenko.app.data.SafMountHelper
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.settingsDividerInset
import kotlinx.coroutines.launch
import com.usesenko.app.ui.components.SwipeRowAction
import com.usesenko.app.ui.components.SwipeRowActions
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoMotion
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.ErrorOutline
import com.usesenko.app.ui.components.SenkoActionButton

/** Authority of on-device storage, the only SAF provider that maps to a POSIX path. */
private const val EXTERNAL_STORAGE_AUTHORITY = "com.android.externalstorage.documents"

/** Used when a tree URI gives no usable folder name. */
private const val FALLBACK_MOUNT_NAME = "mount"

private val LEGACY_STORAGE_PERMISSIONS = arrayOf(
    android.Manifest.permission.READ_EXTERNAL_STORAGE,
    android.Manifest.permission.WRITE_EXTERNAL_STORAGE,
)

/**
 * Settings → External folders. Mirrors iOS MountedFoldersSettingsView.
 *
 * Lists user-picked SAF tree URIs that map to a real host path (only
 * on-device storage is accepted at picker time). Each row shows the access
 * pill, the linux mount path and the source path. Tap → MountDetailScreen;
 * swipe left → remove.
 */
@Composable
fun MountedFoldersScreen(
    store: MountedFoldersStore,
    onBack: () -> Unit,
    onMountClick: (mountId: String) -> Unit,
) {
    val context = LocalContext.current
    val notes = rememberSenkoPassingNoteState()
    val scope = rememberCoroutineScope()
    val entries by store.entries.collectAsState()
    val isAtCapacity = entries.size >= MountedFoldersStore.MAX_MOUNTS
    var draft by remember { mutableStateOf<AddFolderDraft?>(null) }
    // [T-android-mount-picker-landing] Explains, before the system picker opens,
    // that Android forbids mounting the storage root. See initialPickerUri().
    var showPickerIntro by remember { mutableStateOf(false) }

    // Read once now and again on every resume: the user grants the access on a
    // system page and comes back, and the warning row should follow without a restart.
    var hasAllFilesAccess by remember { mutableStateOf(checkAllFilesAccess(context)) }
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val onResume = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) hasAllFilesAccess = checkAllFilesAccess(context)
        }
        lifecycleOwner.lifecycle.addObserver(onResume)
        onDispose { lifecycleOwner.lifecycle.removeObserver(onResume) }
    }

    // Android 10 (Q) base ROMs grant storage through the normal runtime flow, so
    // ask for READ + WRITE directly instead of a Settings page that may not exist
    // (HarmonyOS/EMUI). WRITE drives probeWritable (the R/W badge) and the agent's
    // writes; without it writes "succeed" into a shadow FUSE view.
    // The all-files row shares this launcher, so only Add continues to the picker,
    // and it does on any outcome: a denied write only limits the mount to read-only.
    var pickerFollowsPermission by rememberSaveable { mutableStateOf(false) }
    val legacyStorageLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { results ->
        if (results.values.any { it }) {
            hasAllFilesAccess = checkAllFilesAccess(context)
            scope.launch { store.refreshWritability() }
        }
        if (pickerFollowsPermission) {
            pickerFollowsPermission = false
            showPickerIntro = true
        }
    }

    val pickerLauncher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocumentTree()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        // Cloud providers (Drive, Dropbox, OneDrive) have no POSIX path; the
        // mirror-copy option is deferred.
        if (uri.authority != EXTERNAL_STORAGE_AUTHORITY) {
            notes.show(context.getString(R.string.mount_only_on_device_supported), Icons.Outlined.Info, SenkoMotion.TOAST_LONG.toLong())
            return@rememberLauncherForActivityResult
        }
        if (!SafMountHelper.handlePickerResult(context, uri)) {
            notes.show(context.getString(R.string.mount_add_failed), Icons.Outlined.ErrorOutline, SenkoMotion.TOAST_LONG.toLong())
            return@rememberLauncherForActivityResult
        }
        draft = AddFolderDraft(uri.toString(), defaultMountName(uri))
    }

    fun onAddClick() {
        // On Android 10 a folder can readdir but still EACCES on write unless
        // WRITE_EXTERNAL_STORAGE is granted (the ROM's storage toggle often grants
        // READ only). Ask first so the mount probes writable and Allow writes works.
        if (Build.VERSION.SDK_INT == Build.VERSION_CODES.Q &&
            context.checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            pickerFollowsPermission = true
            legacyStorageLauncher.launch(LEGACY_STORAGE_PERMISSIONS)
        } else {
            showPickerIntro = true
        }
    }

    fun onGrantAllFilesAccess() {
        when {
            // Android 11+: the special All files access page; some OEMs
            // (HarmonyOS/EMUI) lack it, so fall back to app details.
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> runCatching {
                context.startActivity(appSettingsIntent(context, Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION))
            }.onFailure {
                runCatching {
                    context.startActivity(appSettingsIntent(context, Settings.ACTION_APPLICATION_DETAILS_SETTINGS))
                }
            }
            // Android 10: READ for readdir, WRITE for the badge and agent writes.
            Build.VERSION.SDK_INT == Build.VERSION_CODES.Q -> legacyStorageLauncher.launch(LEGACY_STORAGE_PERMISSIONS)
        }
    }

    SettingsPage(
        notes = notes,
        title = stringResource(R.string.settings_mount_external_folders),
        onBack = onBack,
        actions = {
            SenkoIconButton(Icons.Outlined.Add, stringResource(R.string.mount_add_dialog_title), ::onAddClick, selected = null, enabled = !isAtCapacity)
        },
    ) {
        SettingsPageText(stringResource(R.string.mount_folders_info_banner))

        if (!hasAllFilesAccess) {
            SettingsGroup {
                SettingsItem(
                    icon = Icons.Outlined.Warning,
                    iconTint = MaterialTheme.colorScheme.error,
                    title = stringResource(R.string.mount_all_files_access_required),
                    titleColor = MaterialTheme.colorScheme.error,
                    subtitle = stringResource(R.string.mount_all_files_access_required_desc),
                    onClick = ::onGrantAllFilesAccess,
                    showChevron = true,
                )
            }
        }

        if (entries.isEmpty()) {
            SettingsGroup {
                SenkoSectionEmpty(
                    title = stringResource(R.string.mount_folders_empty_title),
                    message = stringResource(R.string.mount_folders_empty_subtitle),
                    icon = Icons.Outlined.FolderShared,
                )
            }
        } else {
            SettingsGroup(
                header = "${stringResource(R.string.mount_folders_title)} · ${entries.size} / ${MountedFoldersStore.MAX_MOUNTS}",
                footer = if (isAtCapacity) stringResource(R.string.mount_folders_limit_reached) else null,
            ) {
                entries.forEach { entry ->
                    key(entry.id) {
                        SwipeToRemove(onRemove = { scope.launch { store.remove(entry.id) } }) {
                            SettingsItem(
                                icon = Icons.Outlined.Folder,
                                title = entry.name,
                                userContent = true,
                                subtitle = mountSubtitle(entry),
                                onClick = { onMountClick(entry.id) },
                                showChevron = true,
                            )
                        }
                    }
                }
            }
        }
    }

    draft?.let { pending ->
        AddMountSheet(
            draft = pending,
            entries = entries,
            onDismiss = { if (!pending.busy) draft = null },
            onConfirm = {
                pending.connect(scope, context.getString(R.string.mount_add_failed),
                    add = { store.add(pending.uri, pending.name, pending.allowWrite) },
                    onConnected = { draft = null },
                    refusal = {
                        if (store.lastAddRefusal != MountedFoldersStore.AddRefusal.AlreadyConnected) null
                        else context.getString(R.string.mount_folder_already_connected)
                    })
            },
        )
    }

    // [T-android-mount-picker-landing] GH#93: the system picker could open at the
    // shared-storage ROOT, where Android greys out "Use this folder" and there is
    // no level to go back to. We can't change the picker's chrome, so we explain
    // the restriction here first and land it somewhere selectable.
    if (showPickerIntro) {
        SenkoDialog(
            title = stringResource(R.string.mount_picker_intro_title),
            text = stringResource(R.string.mount_picker_intro_message),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { showPickerIntro = false }),
                SenkoDialogAction(stringResource(R.string.mount_picker_intro_continue), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = {
                    showPickerIntro = false
                    pickerLauncher.launch(initialPickerUri())
                }),
            ),
            onDismiss = { showPickerIntro = false },
        )
    }
}

/**
 * Swipe to uncover Disconnect, as on the other settings rows (also a screen-reader action on the row).
 * It asks first, with the folder page's own confirmation.
 */
@Composable
private fun SwipeToRemove(onRemove: () -> Unit, content: @Composable () -> Unit) {
    var asking by remember { mutableStateOf(false) }
    if (asking) {
        SenkoDialog(
            title = stringResource(R.string.mount_unmount_title),
            text = stringResource(R.string.mount_unmount_message),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = { asking = false }),
                SenkoDialogAction(stringResource(R.string.mount_unmount_confirm), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    asking = false
                    onRemove()
                }),
            ),
            onDismiss = { asking = false },
        )
    }
    SwipeRowActions(
        actions = listOf(
            SwipeRowAction(
                label = stringResource(R.string.mount_unmount_confirm),
                icon = Icons.Outlined.LinkOff,
                containerColor = MaterialTheme.colorScheme.errorContainer,
                contentColor = MaterialTheme.colorScheme.onErrorContainer,
                onClick = { asking = true },
            ),
        ),
        modifier = Modifier.settingsDividerInset(SettingsMetrics.LabelInsetWithIcon),
        rowColor = MaterialTheme.colorScheme.surfaceContainer,
    ) { content() }
}

/** Linux mount path on the first line, the host source on the second. */
@Composable
internal fun mountSubtitle(entry: MountedFoldersStore.Entry): String {
    val source = entry.sourceDisplayName.ifEmpty { stringResource(R.string.mount_path_unavailable) }
    return "${mountAccessLabel(entry)}\n/var/senko/mounts/${entry.name}\n← $source"
}

/** Availability takes priority over the two independent permission flags. */
@Composable
internal fun mountAccessLabel(entry: MountedFoldersStore.Entry): String = stringResource(when {
    entry.resolvedHostPath == null -> R.string.mount_badge_unavailable
    !entry.isWritable -> R.string.mount_badge_readonly
    !entry.userAllowWrite -> R.string.mount_badge_locked
    else -> R.string.mount_badge_rw
})

/** Name the picked folder, choose whether writes are allowed, then add it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddMountSheet(
    draft: AddFolderDraft,
    entries: List<MountedFoldersStore.Entry>,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val normalized = normalizedMountName(draft.name)
    val duplicate = normalized != null && entries.any { it.name.equals(normalized, ignoreCase = true) }
    val invalid = normalized == null
    val hint = when {
        duplicate -> stringResource(R.string.mount_name_taken)
        invalid -> stringResource(R.string.mount_detail_name_invalid)
        normalized != draft.name -> stringResource(R.string.mount_name_normalized, normalized)
        else -> stringResource(R.string.mount_add_name_hint)
    }

    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = sheetState) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = stringResource(R.string.mount_add_dialog_title),
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
            )
            SettingsItem(
                userContent = true,
                title = stringResource(R.string.mount_add_source_path),
                subtitle = SafMountHelper.treeDisplayPath(Uri.parse(draft.uri)),
            )
            TextFieldRow(
                value = draft.name,
                onValueChange = { draft.name = it },
                enabled = !draft.busy,
                isError = invalid || duplicate,
                label = stringResource(R.string.mount_add_name_label),
                supportingText = hint,
            )
            SwitchRow(
                title = stringResource(R.string.mount_add_allow_writes),
                subtitle = stringResource(R.string.mount_add_allow_writes_desc),
                checked = draft.allowWrite,
                onCheckedChange = { draft.allowWrite = it },
                enabled = !draft.busy,
            )
            draft.error?.let {
                Text(it, color = MaterialTheme.colorScheme.error,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
            }
            Row(
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
            ) {
                SenkoActionButton(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = onDismiss, kind = SenkoActionKind.Secondary, enabled = !draft.busy)
                SenkoActionButton(stringResource(R.string.mount_add_confirm), Icons.Outlined.Add, onClick = onConfirm, enabled = !draft.busy && !invalid && !duplicate)
            }
        }
    }
}

private fun appSettingsIntent(context: Context, action: String): Intent =
    Intent(action, Uri.parse("package:${context.packageName}"))

/**
 * [T-android-mount-picker-landing] Where the system folder picker opens.
 *
 * Null lets the picker choose, and some ROMs pick the shared-storage root, which
 * Android refuses to grant (GH#93). `Documents` is selectable, always present on a
 * real device (a missing initial URI is ignored) and one level below the root, so
 * the breadcrumb still reaches everything else.
 */
private fun initialPickerUri(): Uri? = runCatching {
    DocumentsContract.buildDocumentUri(EXTERNAL_STORAGE_AUTHORITY, "primary:Documents")
}.getOrNull()

/**
 * Whether the runtime can readdir a mounted folder's real contents.
 *
 * - Android 11+: needs MANAGE_EXTERNAL_STORAGE (granted only from a Settings page).
 * - Android 10 (incl. HarmonyOS 2.x / EMUI 11 without an All files access page):
 *   legacy storage feeds the FUSE view and needs READ_EXTERNAL_STORAGE granted.
 * - Below Q: legacy storage is always on.
 */
private fun checkAllFilesAccess(context: Context): Boolean = when {
    Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> Environment.isExternalStorageManager()
    Build.VERSION.SDK_INT == Build.VERSION_CODES.Q ->
        context.checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
    else -> true
}

/**
 * Default mount name from a SAF tree URI: the owning package for
 * `Android/data/<pkg>/files`, otherwise the leaf after the volume's `:`.
 */
internal fun defaultMountName(uri: Uri): String =
    mountNameForDocumentId(runCatching { DocumentsContract.getTreeDocumentId(uri) }.getOrDefault(""))

internal fun mountNameForDocumentId(documentId: String): String {
    val segments = documentId.substringAfter(':').split('/').filter { it.isNotEmpty() }
    if (segments.isEmpty()) return FALLBACK_MOUNT_NAME
    val android = segments.indexOf("Android")
    val isAppData = android >= 0 && segments.getOrNull(android + 1) == "data" && android + 2 < segments.size
    val leaf = if (isAppData) segments[android + 2] else segments.last()
    return leaf.trim().replace('/', '-').replace(' ', '_').ifEmpty { FALLBACK_MOUNT_NAME }
}
