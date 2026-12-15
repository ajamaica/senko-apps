package com.usesenko.app.ui.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage

/**
 * One shared folder: a header (icon, name, linux path, access) and Browse
 * files, which opens the in-app file browser at the folder's host path.
 * The iOS-only "Show in Files app" toggle is not ported; Android has no
 * matching DocumentsProvider wired up yet.
 */
@Composable
fun SharedFolderDetailScreen(folderId: String, onBack: () -> Unit, onBrowseFiles: () -> Unit) {
    val folder = SharedFolderRegistry.find(folderId)
    if (folder == null) {
        // Unknown id: pop out rather than render an empty detail.
        LaunchedEffect(folderId) { onBack() }
        return
    }

    SettingsPage(title = stringResource(R.string.shared_folder_detail_title), onBack = onBack) {
        SettingsGroup {
            SettingsItem(
                leading = { FolderHeaderIcon(folder.icon) },
                title = stringResource(folder.nameRes),
                subtitle = folder.linuxPath,
                userContent = true,
                trailing = { SharedFolderAccessPill(folder.writable) },
            )
        }
        SettingsGroup {
            NavigationRow(
                icon = Icons.Outlined.Folder,
                title = stringResource(R.string.shared_folder_browse_files),
                onClick = onBrowseFiles,
            )
        }
    }
}
