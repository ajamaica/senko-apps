package com.usesenko.app.ui.onboarding

import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowForward
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Mic
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.usesenko.app.ui.components.SenkoActionArrangement
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner

/** Requests are always initiated by a tap; completion never depends on granting access. */
@Composable
fun PermissionWelcome(onDone: () -> Unit) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("permission_welcome", 0) }
    val owner = LocalLifecycleOwner.current
    var revision by remember { mutableIntStateOf(0) }
    var message by remember { mutableStateOf<String?>(null) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        revision++
        message = if (it) context.getString(R.string.permission_welcome_granted) else context.getString(R.string.permission_welcome_denied)
    }
    DisposableEffect(owner) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_RESUME) revision++ }
        owner.lifecycle.addObserver(observer)
        onDispose { owner.lifecycle.removeObserver(observer) }
    }
    fun settings() { context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))) }
    fun needsSettings(permission: String): Boolean {
        val activity = context as? Activity ?: return false
        return prefs.getBoolean(permission, false) &&
            !ActivityCompat.shouldShowRequestPermissionRationale(activity, permission)
    }
    fun request(permission: String) {
        if (needsSettings(permission)) { settings(); return }
        prefs.edit().putBoolean(permission, true).apply()
        launcher.launch(permission)
    }
    val microphone = remember(revision) { ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED }
    val notifications = remember(revision) { NotificationManagerCompat.from(context).areNotificationsEnabled() }
    BackHandler { onDone() }
    Surface(color = MaterialTheme.colorScheme.background, contentColor = MaterialTheme.colorScheme.onBackground) {
        Column(Modifier.fillMaxSize().systemBarsPadding().verticalScroll(rememberScrollState()).padding(24.dp)) {
            Row(Modifier.fillMaxWidth()) {
                Spacer(Modifier.weight(1f))
                SenkoActionButton(stringResource(R.string.onboarding_not_now), Icons.Outlined.Close, onDone,
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
            Text(stringResource(R.string.permission_welcome_eyebrow), color = MaterialTheme.colorScheme.primary, style = MaterialTheme.typography.labelMedium)
            Spacer(Modifier.height(20.dp))
            Text(stringResource(R.string.permission_welcome_title), style = SenkoType.display)
            Spacer(Modifier.height(16.dp))
            Text(stringResource(R.string.permission_welcome_subtitle), color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(24.dp))
            PermissionChoice(stringResource(R.string.permission_welcome_notifications_title), stringResource(R.string.permission_welcome_notifications_reason), notifications, if (Build.VERSION.SDK_INT < 33 || needsSettings(Manifest.permission.POST_NOTIFICATIONS)) stringResource(R.string.permission_welcome_notifications_open_settings) else stringResource(R.string.permission_welcome_notifications_allow), Icons.Outlined.Notifications) {
                if (Build.VERSION.SDK_INT >= 33 && ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) request(Manifest.permission.POST_NOTIFICATIONS) else settings()
            }
            PermissionChoice(stringResource(R.string.permission_welcome_microphone_title), stringResource(R.string.permission_welcome_microphone_reason), microphone, if (needsSettings(Manifest.permission.RECORD_AUDIO)) stringResource(R.string.permission_welcome_microphone_open_settings) else stringResource(R.string.permission_welcome_microphone_allow), Icons.Outlined.Mic) { request(Manifest.permission.RECORD_AUDIO) }
            Text(stringResource(R.string.permission_welcome_other_access), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            message?.let { Text(it, Modifier.padding(top = 12.dp), color = MaterialTheme.colorScheme.primary) }
            SenkoActionButton(stringResource(R.string.permission_welcome_continue), Icons.AutoMirrored.Outlined.ArrowForward, onDone,
                modifier = Modifier.fillMaxWidth().padding(top = SenkoSpace.s24), arrangement = SenkoActionArrangement.Forward)
        }
    }
}

@Composable
private fun PermissionChoice(title: String, reason: String, enabled: Boolean, action: String, icon: ImageVector, onClick: () -> Unit) {
    Column(Modifier.fillMaxWidth().padding(bottom = 24.dp)) {
        Text(title, style = MaterialTheme.typography.titleLarge)
        Text(reason, Modifier.padding(top = 8.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
        SenkoActionButton(if (enabled) stringResource(R.string.enabled) else action, if (enabled) Icons.Outlined.Check else icon, onClick,
            kind = SenkoActionKind.Secondary, enabled = !enabled, modifier = Modifier.padding(top = SenkoSpace.s8))
        HorizontalDivider(Modifier.padding(top = 20.dp))
    }
}
