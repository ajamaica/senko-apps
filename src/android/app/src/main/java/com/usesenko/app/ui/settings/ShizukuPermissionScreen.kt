package com.usesenko.app.ui.settings

import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Launch
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Fullscreen
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.TouchApp
import androidx.compose.material.icons.outlined.Wifi
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.VerifiedUser
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.offload.ShizukuBackend
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.permissions.AndroidPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.LocalPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.PrivilegedBackendSettingsModel
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import androidx.compose.material.icons.outlined.Check

/**
 * Setup for the privileged backend, whichever Shizuku-protocol provider serves
 * it: Shizuku, AXManager or Sui. A status row sits on top; below it, the one
 * step the current state calls for.
 *
 *   NOT_INSTALLED     install links for each provider.
 *   NOT_RUNNING       open the manager, or check again.
 *   NEED_PERMISSION   authorize Senko through the system dialog.
 *   READY             the commands the assistant can now use.
 *
 * On a Sui binder the manager rows stay hidden, because Sui has no app to open.
 */
@Composable
fun ShizukuPermissionScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val suppliedOwner = LocalPermissionSettingsOwner.current
    val notes = rememberSenkoPassingNoteState()
    val model = remember(context, suppliedOwner) {
        PrivilegedBackendSettingsModel(suppliedOwner ?: AndroidPermissionSettingsOwner(context) { notes.show(it, Icons.Outlined.Check) })
    }
    val state by model.state.collectAsState()
    val snap = state.snapshot
    LaunchedEffect(model) { model.observe() }

    val openManager: @Composable () -> Unit = {
        NavigationRow(
            icon = Icons.AutoMirrored.Outlined.OpenInNew,
            title = stringResource(R.string.shizuku_open_btn),
            subtitle = stringResource(R.string.shizuku_open_btn_subtitle),
            onClick = { model.openManager() },
        )
    }

    SettingsPage(title = stringResource(R.string.shizuku_title), onBack = onBack, notes = notes) {
        SettingsGroup(
            header = stringResource(R.string.shizuku_status_header),
            footer = stringResource(R.string.shizuku_status_footer),
        ) {
            val subtitle = when {
                // [T-android-sui-support] Name the live provider so a Sui user
                // can see their root module is what's serving Senko.
                snap.state == ShizukuManager.State.READY && snap.isSui ->
                    stringResource(R.string.shizuku_ready_subtitle_sui, snap.version, snap.uid)
                snap.state == ShizukuManager.State.READY ->
                    stringResource(stateSubtitle(snap.state), snap.version, snap.uid)
                else -> stringResource(stateSubtitle(snap.state))
            }
            SettingsItem(
                icon = Icons.Outlined.VerifiedUser,
                iconTint = stateColor(snap.state),
                title = stringResource(stateTitle(snap.state)),
                subtitle = subtitle,
                trailing = {
                    Text(
                        stringResource(stateBadge(snap.state)),
                        style = MaterialTheme.typography.labelMedium,
                        color = stateColor(snap.state),
                    )
                },
            )
        }

        when {
            // Shizuku, AXManager and Sui speak the same protocol; the user
            // picks one. Each goes to its GitHub Releases page (AXManager isn't
            // on the Play Store, so one source per manager keeps them even).
            state.showInstallLinks -> SettingsGroup(
                header = stringResource(R.string.shizuku_actions_header),
                footer = stringResource(R.string.shizuku_install_footer),
            ) {
                InstallRow(model, R.string.shizuku_install_btn, R.string.shizuku_install_btn_subtitle, ShizukuBackend.SHIZUKU_GITHUB_URL)
                InstallRow(model, R.string.shizuku_install_btn_axmanager, R.string.shizuku_install_btn_axmanager_subtitle, ShizukuBackend.AXMANAGER_GITHUB_URL)
                // [T-android-sui-support] For rooted users: Sui needs no APK
                // and survives reboots.
                InstallRow(model, R.string.shizuku_install_btn_sui, R.string.shizuku_install_btn_sui_subtitle, ShizukuBackend.SUI_GITHUB_URL)
            }

            state.showRecheck -> SettingsGroup(
                header = stringResource(R.string.shizuku_actions_header),
                footer = stringResource(R.string.shizuku_start_footer),
            ) {
                openManager()
                NavigationRow(
                    icon = Icons.Outlined.Refresh,
                    title = stringResource(R.string.shizuku_recheck_btn),
                    subtitle = stringResource(R.string.shizuku_recheck_subtitle),
                    onClick = { model.refresh() },
                )
            }

            state.showAuthorize -> SettingsGroup(
                header = stringResource(R.string.shizuku_actions_header),
                footer = stringResource(if (snap.isSui) R.string.shizuku_grant_footer_sui else R.string.shizuku_grant_footer),
            ) {
                NavigationRow(
                    icon = Icons.Outlined.VerifiedUser,
                    title = stringResource(R.string.shizuku_grant_btn),
                    subtitle = stringResource(R.string.shizuku_grant_subtitle),
                    onClick = { model.authorize() },
                )
                // Sui has no manager activity to open.
                if (state.showManager) openManager()
            }

            // [T-android-sui-capabilities-not-empty] READY lists the real
            // capabilities, one row per android-shizuku-cli command group. The
            // surface is fixed at compile time and identical on Shizuku,
            // AXManager and Sui, so a static list is the right model; without
            // it a Sui user (no "open app" row) saw an empty section.
            state.showCapabilities -> SettingsGroup(
                header = stringResource(R.string.shizuku_capabilities_header),
                footer = stringResource(R.string.shizuku_capabilities_footer),
            ) {
                if (state.showManager) openManager()
                ShizukuCapabilities.forEach { cap ->
                    // The subcommand is a literal CLI token, never localized.
                    SettingsItem(userContent = true, icon = cap.icon, title = cap.name, subtitle = stringResource(cap.descriptionRes))
                }
            }
            else -> Unit
        }
    }
}

@Composable
private fun InstallRow(model: PrivilegedBackendSettingsModel, @StringRes title: Int, @StringRes subtitle: Int, url: String) {
    NavigationRow(
        icon = Icons.Outlined.Download,
        title = stringResource(title),
        subtitle = stringResource(subtitle),
        onClick = { model.install(url) },
    )
}

@StringRes
private fun stateTitle(state: ShizukuManager.State): Int = when (state) {
    ShizukuManager.State.NOT_INSTALLED -> R.string.shizuku_state_not_installed
    ShizukuManager.State.NOT_RUNNING -> R.string.shizuku_state_not_running
    ShizukuManager.State.NEED_PERMISSION -> R.string.shizuku_state_need_permission
    ShizukuManager.State.READY -> R.string.shizuku_state_ready
}

/** A state's explanation; the ready one is a format that takes the version and the user id. */
@StringRes
private fun stateSubtitle(state: ShizukuManager.State): Int = when (state) {
    ShizukuManager.State.NOT_INSTALLED -> R.string.shizuku_state_not_installed_subtitle
    ShizukuManager.State.NOT_RUNNING -> R.string.shizuku_state_not_running_subtitle
    ShizukuManager.State.NEED_PERMISSION -> R.string.shizuku_state_need_permission_subtitle
    ShizukuManager.State.READY -> R.string.shizuku_ready_subtitle
}

@StringRes
private fun stateBadge(state: ShizukuManager.State): Int = when (state) {
    ShizukuManager.State.NOT_INSTALLED -> R.string.shizuku_badge_not_installed
    ShizukuManager.State.NOT_RUNNING -> R.string.shizuku_badge_not_running
    ShizukuManager.State.NEED_PERMISSION -> R.string.shizuku_badge_need_permission
    ShizukuManager.State.READY -> R.string.shizuku_badge_ready
}

/** Ember when ready or actionable, the error colour only when nothing is installed. */
@Composable
private fun stateColor(s: ShizukuManager.State): Color = when (s) {
    ShizukuManager.State.NOT_INSTALLED -> MaterialTheme.colorScheme.error
    ShizukuManager.State.READY -> MaterialTheme.colorScheme.primary
    else -> MaterialTheme.colorScheme.tertiary
}

/** One command group of `android-shizuku-cli`. [name] is the literal CLI word. */
internal data class ShizukuCapability(
    val name: String,
    @StringRes val descriptionRes: Int,
    val icon: ImageVector,
)

/** The command groups shown when the backend is ready, in display order. The raw pass-through has no row. */
internal val ShizukuCapabilities: List<ShizukuCapability> = listOf(
    ShizukuCapability("package", R.string.shizuku_cap_package_desc, Icons.Outlined.Apps),
    ShizukuCapability("permission", R.string.shizuku_cap_permission_desc, Icons.Outlined.Lock),
    ShizukuCapability("activity", R.string.shizuku_cap_activity_desc, Icons.AutoMirrored.Outlined.Launch),
    ShizukuCapability("display", R.string.shizuku_cap_display_desc, Icons.Outlined.Fullscreen),
    ShizukuCapability("settings", R.string.shizuku_cap_settings_desc, Icons.Outlined.Settings),
    ShizukuCapability("user", R.string.shizuku_cap_user_desc, Icons.Outlined.Person),
    ShizukuCapability("network", R.string.shizuku_cap_network_desc, Icons.Outlined.Wifi),
    ShizukuCapability("input", R.string.shizuku_cap_input_desc, Icons.Outlined.TouchApp),
    ShizukuCapability("notification", R.string.shizuku_cap_notification_desc, Icons.Outlined.Notifications),
    ShizukuCapability("file", R.string.shizuku_cap_file_desc, Icons.Outlined.Folder),
    ShizukuCapability("device", R.string.shizuku_cap_device_desc, Icons.Outlined.PhoneAndroid),
    ShizukuCapability("service", R.string.shizuku_cap_service_desc, Icons.Outlined.Dns),
)
