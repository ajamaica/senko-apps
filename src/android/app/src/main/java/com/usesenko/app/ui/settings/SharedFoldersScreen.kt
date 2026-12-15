package com.usesenko.app.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Extension
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Psychology
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius

/**
 * Settings → Shared folders. Mirrors iOS SharedFoldersView.
 *
 * Three fixed entries (Shared R/W, Skills and Memory read-only) expose the
 * /var/senko/{shared,skills,memory} dirs to a native browse UI. Skills and
 * Memory are maintained by agent tools, so they stay read-only here.
 */
@Composable
fun SharedFoldersScreen(onBack: () -> Unit, onFolderClick: (folderId: String) -> Unit) {
    SettingsPage(title = stringResource(R.string.shared_folders_title), onBack = onBack) {
        SettingsPageText(stringResource(R.string.shared_folders_info_banner))
        SettingsGroup {
            SharedFolderRegistry.entries.forEach { folder ->
                SettingsItem(
                    icon = folder.icon,
                    title = stringResource(folder.nameRes),
                    subtitle = folder.linuxPath,
                    userContent = true,
                    onClick = { onFolderClick(folder.id) },
                    showChevron = true,
                    trailing = { SharedFolderAccessPill(folder.writable) },
                )
            }
        }
    }
}

/** R/W or read-only pill for a shared folder. */
@Composable
internal fun SharedFolderAccessPill(writable: Boolean) {
    if (writable) {
        FolderAccessPill(stringResource(R.string.mount_badge_rw), MaterialTheme.colorScheme.primary)
    } else {
        FolderAccessPill(stringResource(R.string.shared_folder_readonly), MaterialTheme.colorScheme.tertiary)
    }
}

/** A small tinted access label, shared by the shared-folder and mount screens. */
@Composable
internal fun FolderAccessPill(label: String, color: Color) {
    Text(
        text = label,
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.SemiBold,
        color = color,
        modifier = Modifier
            .widthIn(max = 120.dp)
            .background(color.copy(alpha = 0.12f), RoundedCornerShape(SenkoRadius.sm))
            .padding(horizontal = 6.dp, vertical = 2.dp),
    )
}

/** Leading tile for a folder header row: the icon in ember on a soft ember square. */
@Composable
internal fun FolderHeaderIcon(icon: ImageVector) {
    Box(
        modifier = Modifier
            .size(SettingsMetrics.IconFrame)
            .background(MaterialTheme.colorScheme.primary.copy(alpha = 0.12f), RoundedCornerShape(SenkoRadius.sm)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(SenkoIconSize.control))
    }
}

/** A fixed folder under /var/senko. [linuxPath] is the path the agent sees. */
internal data class SharedFolderEntry(
    val id: String,
    val nameRes: Int,
    val linuxPath: String,
    val writable: Boolean,
    val icon: ImageVector,
)

/** The fixed folders, in display order. Ids reach navigation routes. */
internal object SharedFolderRegistry {
    val entries: List<SharedFolderEntry> = listOf(
        SharedFolderEntry(
            id = "shared",
            nameRes = R.string.shared_folder_name_shared,
            linuxPath = "/var/senko/shared",
            writable = true,
            icon = Icons.Outlined.Folder,
        ),
        SharedFolderEntry(
            id = "skills",
            nameRes = R.string.shared_folder_name_skills,
            linuxPath = "/var/senko/skills",
            writable = false,
            icon = Icons.Outlined.Extension,
        ),
        SharedFolderEntry(
            id = "memory",
            nameRes = R.string.shared_folder_name_memory,
            linuxPath = "/var/senko/memory",
            writable = false,
            icon = Icons.Outlined.Psychology,
        ),
    )

    fun find(id: String): SharedFolderEntry? = entries.firstOrNull { it.id == id }
}
