@file:JvmName("BackgroundSettingsScreenKt")

package com.usesenko.app.ui.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.BatteryFull
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.Repeat
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.NotificationsActive
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.suggestions.SuggestionKind
import com.usesenko.app.suggestions.SuggestionOptInActions
import com.usesenko.app.suggestions.SuggestionSettings
import com.usesenko.app.suggestions.rememberSuggestionTurnOn
import com.usesenko.app.ui.settings.background.AndroidBackgroundActivityOwner
import com.usesenko.app.ui.settings.background.BackgroundActivitySettingsModel
import com.usesenko.app.ui.settings.background.BackgroundActivityState
import com.usesenko.app.ui.settings.background.LocalBackgroundActivityOwner
import com.usesenko.app.ui.settings.kit.NavigationRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow

@Composable
fun BackgroundSettingsScreen(onBack: () -> Unit) {
    val environment = LocalContext.current
    val providedOwner = LocalBackgroundActivityOwner.current
    val controller = remember(environment, providedOwner) {
        BackgroundActivitySettingsModel(providedOwner ?: AndroidBackgroundActivityOwner(environment))
    }
    val displayed by controller.state.collectAsState()
    ObserveBackgroundActivity(controller)
    SettingsPage(title = stringResource(R.string.bg_section_header), onBack = onBack) {
        BackgroundAccess(controller, displayed)
        BackgroundNotifications(controller, displayed)
        SuggestionsGroup(notificationsAllowed = displayed.grants.notificationsAllowed)
        BackgroundProgress(controller, displayed)
    }
}

@Composable
private fun ObserveBackgroundActivity(controller: BackgroundActivitySettingsModel) {
    LaunchedEffect(controller) { controller.observe() }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle, controller) {
        val subscription = LifecycleEventObserver { _, change ->
            if (change == Lifecycle.Event.ON_RESUME) controller.onResume()
        }
        lifecycle.addObserver(subscription)
        onDispose { lifecycle.removeObserver(subscription) }
    }
}

@Composable
private fun BackgroundAccess(controller: BackgroundActivitySettingsModel, displayed: BackgroundActivityState) {
    SettingsGroup(
        header = stringResource(R.string.battery_opt_section_title),
        footer = stringResource(R.string.battery_opt_section_footer),
    ) {
        NavigationRow(
            title = stringResource(R.string.battery_opt_row_title),
            icon = Icons.Outlined.BatteryFull,
            subtitle = stringResource(
                if (displayed.grants.ignoringBatteryOptimizations) R.string.battery_opt_already_exempt
                else R.string.battery_opt_request_subtitle,
            ),
            onClick = controller::battery,
        )
    }
    if (controller.environment.needsOemGuidance) {
        SettingsGroup(
            header = stringResource(R.string.rom_autostart_section_title),
            footer = stringResource(R.string.rom_autostart_section_footer, controller.environment.vendorName),
        ) {
            NavigationRow(
                title = stringResource(R.string.rom_autostart_row_title),
                icon = Icons.Outlined.RestartAlt,
                subtitle = stringResource(R.string.rom_autostart_row_subtitle, controller.environment.vendorName),
                onClick = controller::oemAutostart,
            )
        }
    }
}

@Composable
private fun BackgroundNotifications(controller: BackgroundActivitySettingsModel, displayed: BackgroundActivityState) {
    SettingsGroup(
        header = stringResource(R.string.settings_section_notifications),
        footer = stringResource(R.string.settings_task_notifications_footer),
    ) {
        SwitchRow(
            title = stringResource(R.string.settings_task_notifications),
            icon = Icons.Outlined.NotificationsActive,
            checked = displayed.taskNotificationsEnabled,
            onCheckedChange = controller::setTaskNotifications,
        )
        NavigationRow(
            title = stringResource(R.string.bg_device_notifications),
            icon = Icons.Outlined.PhoneAndroid,
            subtitle = stringResource(
                if (displayed.grants.notificationsAllowed) R.string.bg_notifications_allowed
                else R.string.bg_notifications_blocked,
            ),
            onClick = controller::notifications,
        )
    }
}

@Composable
private fun BackgroundProgress(controller: BackgroundActivitySettingsModel, displayed: BackgroundActivityState) {
    SettingsGroup(
        header = stringResource(R.string.bg_progress_section),
        footer = stringResource(
            if (displayed.needsOverlayGrant) R.string.settings_bg_overlay_permission_needed
            else R.string.settings_bg_overlay_footer,
        ),
    ) {
        SwitchRow(
            title = stringResource(R.string.settings_bg_overlay),
            icon = Icons.Outlined.Layers,
            checked = displayed.overlayWanted,
            onCheckedChange = controller::setOverlayWanted,
        )
        if (displayed.needsOverlayGrant) {
            NavigationRow(
                title = stringResource(R.string.bg_allow_overlay),
                icon = Icons.AutoMirrored.Outlined.OpenInNew,
                onClick = controller::overlayGrant,
            )
        }
    }
    SettingsGroup(
        footer = stringResource(
            if (displayed.grants.liveUpdatesCapable) R.string.settings_dynamic_island_footer
            else R.string.settings_dynamic_island_unsupported,
        ),
    ) {
        SwitchRow(
            title = stringResource(R.string.settings_dynamic_island),
            icon = Icons.Outlined.Bolt,
            checked = displayed.liveUpdatesEnabled,
            enabled = displayed.grants.liveUpdatesCapable,
            onCheckedChange = controller::setLiveUpdates,
        )
    }
}

/**
 * Suggestions are not observable, so the switches hold Compose state seeded from [SuggestionSettings]
 * and write through to it. The visible state changes synchronously so a switch never flickers.
 */
@Composable
private fun SuggestionsGroup(notificationsAllowed: Boolean) {
    val context = LocalContext.current
    val settings = remember(context) { SuggestionSettings(context) }
    var masterOn by remember { mutableStateOf(settings.enabled) }
    val kindStates = remember { SuggestionKind.entries.associateWith { mutableStateOf(settings.isOn(it)) } }
    // Turning on always turns suggestions on; a missing permission is asked for, or, when it was already
    // denied, the app's notification settings open. The footer says when notifications are off.
    val turnOn = rememberSuggestionTurnOn { masterOn = true }
    // Notifications granted again in system settings: the alarms were cleared while they were off.
    var wasAllowed by remember { mutableStateOf(notificationsAllowed) }
    LaunchedEffect(notificationsAllowed) {
        if (notificationsAllowed && !wasAllowed && masterOn) SuggestionOptInActions.replanAsync(context)
        wasAllowed = notificationsAllowed
    }
    SettingsGroup(
        header = stringResource(R.string.suggestion_settings_header),
        footer = if (notificationsAllowed) null else stringResource(R.string.suggestion_settings_notifications_off),
    ) {
        SwitchRow(
            icon = Icons.Outlined.NotificationsActive,
            title = stringResource(R.string.suggestion_settings_master),
            subtitle = stringResource(R.string.suggestion_settings_master_detail),
            checked = masterOn,
            onCheckedChange = { on ->
                if (on) {
                    masterOn = true
                    turnOn()
                } else {
                    masterOn = false
                    SuggestionOptInActions.replanAsync(context, cancelAll = true) { it.enabled = false }
                }
            },
        )
        val kinds = listOf(
            Triple(SuggestionKind.TOMORROW_BRIEF, R.string.suggestion_settings_brief, R.string.suggestion_settings_brief_detail),
            Triple(SuggestionKind.MAKE_ROUTINE, R.string.suggestion_settings_routine, R.string.suggestion_settings_routine_detail),
            Triple(SuggestionKind.PICK_UP, R.string.suggestion_settings_pick_up, R.string.suggestion_settings_pick_up_detail),
            Triple(SuggestionKind.TRY_THIS, R.string.suggestion_settings_try_this, R.string.suggestion_settings_try_this_detail),
        )
        val icons = mapOf(
            SuggestionKind.TOMORROW_BRIEF to Icons.Outlined.CalendarMonth,
            SuggestionKind.MAKE_ROUTINE to Icons.Outlined.Repeat,
            SuggestionKind.PICK_UP to Icons.Outlined.ChatBubbleOutline,
            SuggestionKind.TRY_THIS to Icons.Outlined.Lightbulb,
        )
        kinds.forEach { (kind, title, detail) ->
            var on by kindStates.getValue(kind)
            SwitchRow(
                icon = icons.getValue(kind),
                title = stringResource(title),
                subtitle = stringResource(detail),
                checked = on,
                enabled = masterOn,
                onCheckedChange = { value ->
                    on = value
                    SuggestionOptInActions.replanAsync(context, cancel = if (value) null else kind) { it.set(kind, value) }
                },
            )
        }
    }
}
