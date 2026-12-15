package com.usesenko.app.ui.settings

import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Fingerprint
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.security.AppLock
import com.usesenko.app.security.AppLockState
import com.usesenko.app.security.DeviceAuth
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import kotlinx.coroutines.launch

@StringRes
private fun idleLabel(seconds: Int): Int = when (seconds) {
    AppLockState.LOCK_ON_EXIT -> R.string.app_lock_on_exit
    30 -> R.string.app_lock_30_seconds
    60 -> R.string.app_lock_1_minute
    300 -> R.string.app_lock_5_minutes
    600 -> R.string.app_lock_10_minutes
    900 -> R.string.app_lock_15_minutes
    3600 -> R.string.app_lock_1_hour
    else -> R.string.app_lock_never
}

@Composable
fun AppLockSettingsScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val enabled by AppLock.enabled.collectAsState()
    var idleSeconds by remember { mutableIntStateOf(AppLock.idleSeconds(context)) }
    var busy by remember { mutableStateOf(false) }

    SettingsPage(title = stringResource(R.string.settings_app_lock), onBack = onBack) {
        SettingsGroup(footer = stringResource(R.string.app_lock_footer)) {
            SwitchRow(
                icon = Icons.Outlined.Fingerprint,
                title = stringResource(R.string.app_lock_lock_senko),
                checked = enabled,
                enabled = !busy,
                onCheckedChange = { value ->
                    busy = true
                    scope.launch {
                        AppLock.setEnabled(context, value)
                        busy = false
                    }
                },
            )
        }
        if (enabled) {
            SettingsGroup(header = stringResource(R.string.app_lock_after)) {
                AppLock.idleOptions.forEach { seconds ->
                    ChoiceRow(
                        title = stringResource(idleLabel(seconds)),
                        selected = idleSeconds == seconds,
                        onSelect = {
                            // "Never" turns the lock off in effect, so it asks like the switch does.
                            if (seconds != AppLockState.NEVER) {
                                idleSeconds = seconds
                                AppLock.setIdleSeconds(context, seconds)
                            } else if (!busy) {
                                busy = true
                                scope.launch {
                                    if (DeviceAuth.authenticate(context, context.getString(R.string.app_lock_unlock_reason))) {
                                        idleSeconds = seconds
                                        AppLock.setIdleSeconds(context, seconds)
                                    }
                                    busy = false
                                }
                            }
                        },
                    )
                }
            }
        }
    }
}
