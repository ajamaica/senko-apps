@file:JvmName("SystemPermissionsScreenKt")

package com.usesenko.app.ui.settings

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material.icons.outlined.RecordVoiceOver
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.permissions.AndroidPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.LocalPermissionSettingsOwner
import com.usesenko.app.ui.settings.permissions.SystemPermissionsSettingsModel
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState

@Composable
fun SystemPermissionsScreen(onBack: () -> Unit) {
    val environment = LocalContext.current
    val providedOwner = LocalPermissionSettingsOwner.current
    val notes = rememberSenkoPassingNoteState()
    val controller = remember(environment, providedOwner) {
        SystemPermissionsSettingsModel(providedOwner ?: AndroidPermissionSettingsOwner(environment) { notes.show(it, Icons.Outlined.Check) })
    }
    val displayed by controller.state.collectAsState()
    SettingsPage(title = stringResource(R.string.system_permissions_title), onBack = onBack, notes = notes) {
        SettingsGroup(
            header = stringResource(R.string.voice_correction_section),
            footer = stringResource(R.string.voice_correction_footer),
        ) {
            SwitchRow(
                title = stringResource(R.string.voice_correction_toggle),
                icon = Icons.Outlined.RecordVoiceOver,
                checked = displayed.correctionEnabled,
                onCheckedChange = controller::setCorrectionEnabled,
            )
            DestructiveRow(
                title = stringResource(R.string.voice_correction_clear),
                icon = Icons.Outlined.DeleteSweep,
                onClick = controller::showClear,
            )
        }
    }
    if (displayed.confirmingClear) {
        SenkoDialog(
            title = stringResource(R.string.voice_correction_clear_title),
            text = null,
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.voice_correction_consent_not_now), Icons.Outlined.Close, onClick = controller::dismissClear),
                SenkoDialogAction(stringResource(R.string.voice_correction_clear), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = controller::clearCorrection),
            ),
            onDismiss = controller::dismissClear,
        )
    }
}
