package com.usesenko.app.ui.settings

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.DataObject
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Contacts
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.LocationOn
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Nfc
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.Photo
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.Sensors
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.outlined.Slideshow
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import com.usesenko.app.R
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.PermissionCategory
import com.usesenko.app.offload.OffloadPermissionManager.PermissionLevel
import com.usesenko.app.offload.ShizukuManager
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SettingsPageText
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.settingsDividerInset
import com.usesenko.app.ui.settings.permissions.AndroidPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.LocalPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.ToolPermissionsSettingsModel
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState

/**
 * Agent tool permissions: one tri-state policy per tool (Allow / Ask / Don't
 * allow), plus the Shizuku-protocol privileged backend, the senko-config master switch, app
 * permissions and Reset all.
 *
 * Order reads configuration → privacy → system integrations.
 */
@Composable
fun OffloadPermissionScreen(
    onBack: () -> Unit,
    // [T-android-privileged-backend] Opens the Shizuku / AXManager / Sui screen.
    onOpenPrivilegedBackend: () -> Unit = {},
) {
    val context = LocalContext.current
    val suppliedOwner = LocalPermissionSettingsOwner.current
    val notes = rememberSenkoPassingNoteState()
    val model = remember(context, suppliedOwner) {
        ToolPermissionsSettingsModel(suppliedOwner ?: AndroidPermissionSettingsOwner(context) { notes.show(it, Icons.Outlined.Check) })
    }
    val state by model.state.collectAsState()
    LaunchedEffect(model) { model.observe() }
    val categories = remember {
        OffloadPermissionManager.toolRegistry.filter { it.showInSettings }
            .groupBy { it.category }.filterKeys { it != PermissionCategory.INTEGRATIONS }
    }
    val configEnabled = state.configEnabled
    val shizuku = state.privileged
    val confirmReset = state.confirmingReset

    SettingsPage(title = stringResource(R.string.perm_title), onBack = onBack, notes = notes) {
        SettingsPageText(stringResource(R.string.perm_intro))

        categories.forEach { (category, tools) ->
            SettingsGroup(header = stringResource(categoryHeaderRes(category))) {
                tools.forEach { tool ->
                    PolicyRow(
                        model = model,
                        toolName = tool.toolName,
                        title = toolTitle(tool),
                        description = stringResource(toolReasonRes(tool.toolName)),
                        icon = toolIcon(tool.toolName),
                    )
                }
            }
        }

        // [T-android-privileged-backend] Shizuku and AXManager share one binder
        // slot and protocol; toolName stays "shizuku_cli" so existing grants hold.
        IntegrationGroup(
            model = model,
            icon = Icons.Outlined.Shield,
            header = stringResource(R.string.perm_section_privileged_backend),
            footer = stringResource(R.string.perm_shizuku_section_footer),
            toolName = "shizuku_cli",
            description = stringResource(R.string.perm_privileged_cli_description),
            systemReady = shizuku.state == ShizukuManager.State.READY,
            systemStatus = stringResource(shizukuStatusRes(shizuku.state)),
            systemAction = null,
            onSystemAction = onOpenPrivilegedBackend,
            // The status row always opens the setup page, even when ready.
            onStatusClick = onOpenPrivilegedBackend,
        )

        // T-config: master switch for the senko-config CLI.
        SettingsGroup(
            header = stringResource(R.string.perm_section_config_tool),
            footer = stringResource(R.string.perm_senko_config_desc),
        ) {
            SwitchRow(
                title = stringResource(R.string.perm_allow_senko_config),
                checked = configEnabled,
                onCheckedChange = { model.setConfigEnabled(it) },
            )
        }

        SettingsGroup(footer = stringResource(R.string.perm_device_access_detail)) {
            NavigationRow(
                title = stringResource(R.string.perm_device_access),
                onClick = { model.openAppInfo() },
            )
        }

        SettingsGroup(footer = stringResource(R.string.perm_default_assistant_detail)) {
            NavigationRow(
                icon = Icons.Outlined.Mic,
                title = stringResource(R.string.perm_default_assistant),
                onClick = { model.openDefaultApps() },
            )
        }

        SettingsGroup {
            DestructiveRow(
                icon = Icons.Outlined.RestartAlt,
                title = stringResource(R.string.perm_reset_all),
                onClick = { model.showReset() },
            )
        }
    }

    if (confirmReset) {
        SenkoDialog(
            title = stringResource(R.string.perm_reset_confirm_title),
            text = stringResource(R.string.perm_reset_confirm_text),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { model.dismissReset() }),
                SenkoDialogAction(stringResource(R.string.perm_reset_confirm), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    model.reset()
                }),
            ),
            onDismiss = { model.dismissReset() },
        )
    }
}

/**
 * T336: one system integration CLI.
 *
 *   [icon] CLI title / one-line description
 *   Agent permission          Allow ›
 *   System authorization      status
 *   (when not ready and no [onStatusClick]) [systemAction] ›
 *
 * With [onStatusClick] the status row is a navigation entry, always shown, and
 * the separate action row is omitted.
 */
@Composable
private fun IntegrationGroup(
    model: ToolPermissionsSettingsModel,
    icon: ImageVector,
    header: String,
    footer: String,
    toolName: String,
    description: String,
    systemReady: Boolean,
    systemStatus: String,
    systemAction: String?,
    onSystemAction: () -> Unit,
    onStatusClick: (() -> Unit)? = null,
) {
    SettingsGroup(header = header, footer = footer) {
        SettingsItem(
            icon = icon,
            title = stringResource(toolTitleRes(toolName)),
            subtitle = description,
        )
        PolicyRow(
            model = model,
            toolName = toolName,
            title = stringResource(R.string.perm_agent_policy),
            description = null,
            icon = null,
        )
        SettingsItem(
            title = stringResource(R.string.perm_system_authorization),
            onClick = onStatusClick,
            showChevron = onStatusClick != null,
            trailing = {
                Text(
                    systemStatus,
                    style = MaterialTheme.typography.labelLarge,
                    color = if (systemReady) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                )
            },
        )
        if (onStatusClick == null && !systemReady && systemAction != null) {
            NavigationRow(title = systemAction, onClick = onSystemAction)
        }
    }
}

/**
 * A tool's tri-state policy. Shows the current level in ember; tapping opens a
 * single-choice dialog. Follows changes made elsewhere (Reset all, the
 * assistant's settings tool) through the prefs listener.
 */
@Composable
private fun PolicyRow(model: ToolPermissionsSettingsModel, toolName: String, title: String, description: String?, icon: ImageVector?) {
    val state by model.state.collectAsState()
    val level = state.levels.getValue(toolName)
    val choosing = state.choosingTool == toolName

    val labelInset = if (icon != null) SettingsMetrics.LabelInsetWithIcon else SettingsMetrics.RowHorizontalPadding
    Column(
        Modifier
            .settingsDividerInset(labelInset)
            .fillMaxWidth()
            .clickable { model.choose(toolName) },
    ) {
        SettingsItem(
            icon = icon,
            title = title,
            subtitle = description,
            showChevron = true,
        )
        Text(
            levelName(level),
            style = MaterialTheme.typography.bodyMedium,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.padding(
                start = labelInset,
                end = SettingsMetrics.RowHorizontalPadding,
                bottom = SettingsMetrics.RowVerticalPadding,
            ),
        )
    }

    if (choosing) {
        SenkoDialog(
            title = if (description == null) stringResource(toolTitleRes(toolName)) else title,
            text = null,
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.common_cancel), Icons.Outlined.Close, onClick = { model.dismissChoice() }),
            ),
            onDismiss = { model.dismissChoice() },
        ) {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    Column(Modifier.selectableGroup()) {
                        for (option in PermissionLevel.entries) {
                            ChoiceRow(
                                title = levelName(option),
                                subtitle = stringResource(levelDetailRes(option)),
                                selected = level == option,
                                onSelect = {
                                    model.select(toolName, option)
                                },
                            )
                        }
                    }
                    Text(
                        stringResource(R.string.perm_policy_detail),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.fillMaxWidth().padding(top = SenkoSpace.s8),
                    )
                }
        }
    }
}

private fun categoryHeaderRes(category: PermissionCategory): Int = when (category) {
    PermissionCategory.PRIVACY -> R.string.perm_section_privacy
    PermissionCategory.MEDIA -> R.string.perm_section_media
    PermissionCategory.SYSTEM -> R.string.perm_section_system
    // Rendered by IntegrationGroup; kept for exhaustiveness.
    PermissionCategory.INTEGRATIONS -> R.string.perm_section_privileged_backend
}

private fun toolReasonRes(toolName: String): Int = when (toolName) {
    "calendar" -> R.string.perm_reason_calendar
    "location" -> R.string.perm_reason_location
    "clipboard" -> R.string.perm_reason_clipboard
    "contacts" -> R.string.perm_reason_contacts
    "photos" -> R.string.perm_reason_photos
    "documents" -> R.string.office_perm_reason_documents
    "sheets" -> R.string.sheets_perm_reason
    "videos" -> R.string.videos_perm_reason
    "slides" -> R.string.office_slides_empty_message
    "images" -> R.string.create_edit_images
    "code" -> R.string.code_perm_reason
    OffloadPermissionManager.MACHINES_TOOL -> R.string.code_machines_perm_reason
    OffloadPermissionManager.BROWSER_SCRIPT_TOOL -> R.string.perm_reason_browser_script
    "sensors" -> R.string.perm_reason_sensors
    "nfc" -> R.string.perm_reason_nfc
    else -> R.string.perm_policy_detail
}

private fun toolIcon(toolName: String): ImageVector = when (toolName) {
    "calendar" -> Icons.Outlined.CalendarMonth
    "location" -> Icons.Outlined.LocationOn
    "clipboard" -> Icons.Outlined.ContentPaste
    "contacts" -> Icons.Outlined.Contacts
    "photos" -> Icons.Outlined.Photo
    "documents" -> Icons.Outlined.Description
    "sheets" -> Icons.Outlined.TableChart
    "videos" -> Icons.Outlined.Movie
    "slides" -> Icons.Outlined.Slideshow
    "images" -> Icons.Outlined.Image
    "code" -> Icons.Outlined.Code
    OffloadPermissionManager.MACHINES_TOOL -> Icons.Outlined.Dns
    OffloadPermissionManager.BROWSER_SCRIPT_TOOL -> Icons.Outlined.DataObject
    "sensors" -> Icons.Outlined.Sensors
    "nfc" -> Icons.Outlined.Nfc
    "notification" -> Icons.Outlined.Notifications
    else -> Icons.Outlined.Shield
}

/** The translated title of a tool, or 0 when it has none. */
private fun toolTitleRes(toolName: String): Int = when (toolName) {
    "calendar" -> R.string.perm_tool_calendar
    "location" -> R.string.perm_tool_location
    "clipboard" -> R.string.perm_tool_clipboard
    "contacts" -> R.string.perm_tool_contacts
    "photos" -> R.string.perm_tool_photos
    "videos" -> R.string.videos_perm_tool
    "code" -> R.string.code_title
    OffloadPermissionManager.MACHINES_TOOL -> R.string.code_machines_title
    OffloadPermissionManager.BROWSER_SCRIPT_TOOL -> R.string.perm_tool_browser_script
    "notification" -> R.string.tasks_notification_access
    "sensors" -> R.string.perm_tool_sensors
    "nfc" -> R.string.perm_tool_nfc
    "shizuku_cli" -> R.string.perm_tool_shizuku_cli
    // The office tools are named after their apps, in the app's language. The image tool keeps "Images": "Photos" is
    // the device's photo library two rows away.
    "images" -> R.string.perm_tool_images
    "documents" -> R.string.office_documents_title
    "slides" -> R.string.office_tab_slides
    "sheets" -> R.string.office_tab_sheets
    else -> 0
}

/** Falls back to the registry's own name for a tool without a translated title. */
@Composable
private fun toolTitle(tool: OffloadPermissionManager.ToolPermissionInfo): String {
    val res = toolTitleRes(tool.toolName)
    return if (res == 0) tool.displayName else stringResource(res)
}

@Composable
private fun levelName(level: PermissionLevel): String = stringResource(
    when (level) {
        PermissionLevel.BYPASS -> R.string.perm_level_bypass
        PermissionLevel.ASK_ONCE -> R.string.perm_level_ask_once
        PermissionLevel.NOT_ALLOWED -> R.string.perm_level_not_allowed
    },
)

private fun levelDetailRes(level: PermissionLevel): Int = when (level) {
    PermissionLevel.BYPASS -> R.string.perm_allow_detail
    PermissionLevel.ASK_ONCE -> R.string.perm_ask_detail
    PermissionLevel.NOT_ALLOWED -> R.string.perm_deny_detail
}

private fun shizukuStatusRes(state: ShizukuManager.State): Int = when (state) {
    ShizukuManager.State.NOT_INSTALLED -> R.string.shizuku_state_not_installed
    ShizukuManager.State.NOT_RUNNING -> R.string.shizuku_state_not_running
    ShizukuManager.State.NEED_PERMISSION -> R.string.shizuku_state_need_permission
    ShizukuManager.State.READY -> R.string.shizuku_state_ready
}
