package com.usesenko.app.suggestions

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.ui.camera.findActivity
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.theme.LocalSenkoPalette
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoLinework
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import java.util.concurrent.Executors

/**
 * Settings writes, cancels and replans for suggestions. All of it runs on one background thread, in tap
 * order, because the scheduler and [SuggestionSettings.lock] can block on calendar and chat reads.
 * Shared by the Home card and Settings.
 */
internal object SuggestionOptInActions {
    private val executor = Executors.newSingleThreadExecutor { r -> Thread(r, "suggestion-replan").apply { isDaemon = true } }

    /** Runs [write] under the settings lock, then the cancels, then a replan, all off the main thread. */
    fun replanAsync(
        context: Context,
        cancel: SuggestionKind? = null,
        cancelAll: Boolean = false,
        write: ((SuggestionSettings) -> Unit)? = null,
    ) {
        val app = context.applicationContext
        executor.execute {
            runCatching {
                if (write != null) synchronized(SuggestionSettings.lock) { write(SuggestionSettings(app)) }
                if (cancelAll) SuggestionScheduler.cancel(app, null)
                else if (cancel != null) SuggestionScheduler.cancel(app, cancel)
                SuggestionScheduler.replan(app)
            }
        }
    }

    fun openNotificationSettings(context: Context) {
        runCatching {
            context.startActivity(
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }
}

/**
 * Returns an action that turns suggestions on, whatever happens to notification access: the person has opted
 * in, and nothing is planned until notifications are allowed. It asks for access (API 33+) when it was never
 * asked; it opens the app's notification settings only when access was already denied before the tap, never
 * right after the person declines the prompt. [onDone] runs once the prompt, if any, has answered.
 */
@Composable
internal fun rememberSuggestionTurnOn(onDone: () -> Unit): () -> Unit {
    val context = LocalContext.current
    val done by rememberUpdatedState(onDone)
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        // Granted or declined: suggestions stay on, and a decline is not followed by system settings.
        SuggestionOptInActions.replanAsync(context)
        done()
    }
    return {
        SuggestionOptInActions.replanAsync(context) { it.enabled = true }
        val permission = Manifest.permission.POST_NOTIFICATIONS
        val canAsk = Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, permission) != PackageManager.PERMISSION_GRANTED
        // Shared with onboarding's permission screen, which records the same key when it asks.
        val asked = context.getSharedPreferences(PERMISSION_PREFS, Context.MODE_PRIVATE)
        val rationale = canAsk && context.findActivity()?.let { ActivityCompat.shouldShowRequestPermissionRationale(it, permission) } == true
        val step = SuggestionOptIn.permissionStep(
            notificationsOn = NotificationManagerCompat.from(context).areNotificationsEnabled(),
            canAsk = canAsk, askedBefore = asked.getBoolean(permission, false), rationale = rationale,
        )
        when (step) {
            SuggestionOptIn.PermissionStep.ASK -> {
                asked.edit().putBoolean(permission, true).apply()
                launcher.launch(permission)
            }
            SuggestionOptIn.PermissionStep.OPEN_SETTINGS -> {
                SuggestionOptInActions.openNotificationSettings(context)
                done()
            }
            SuggestionOptIn.PermissionStep.NONE -> done()
        }
    }
}

private const val PERMISSION_PREFS = "permission_welcome"

/** Shows nothing, and takes no space, until [SuggestionOptIn.showsCard] says so. */
@Composable
fun SuggestionOptInCard(sessionCount: Int) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences(SuggestionSettings.FILE, Context.MODE_PRIVATE) }
    var dismissed by remember { mutableStateOf(prefs.getBoolean(SuggestionOptIn.CARD_DISMISSED_KEY, false)) }
    var enabled by remember { mutableStateOf(SuggestionSettings(context).enabled) }
    // The permission prompt reports back to this composition, so the card stays until it has answered.
    val turnOn = rememberSuggestionTurnOn {
        enabled = true
        dismissed = true
    }
    if (!SuggestionOptIn.showsCard(sessionCount, enabled, dismissed)) return
    fun persistDismissal() { prefs.edit().putBoolean(SuggestionOptIn.CARD_DISMISSED_KEY, true).apply() }

    val colors = MaterialTheme.colorScheme
    Column(Modifier.padding(bottom = SenkoSpace.s12)) {
        Surface(
            shape = RoundedCornerShape(SenkoRadius.lg),
            color = LocalSenkoPalette.current.promo,
            border = BorderStroke(SenkoBorder.regular, colors.primary.copy(alpha = 0.20f)),
        ) {
            Box(Modifier.fillMaxWidth()) {
                SenkoLinework(Modifier.matchParentSize(), broad = true)
                Column(Modifier.fillMaxWidth().padding(SenkoSpace.s18), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s14)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
                        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                            Text(
                                stringResource(R.string.suggestion_card_title),
                                style = SenkoType.title,
                                color = colors.onSurface,
                            )
                            Text(
                                stringResource(R.string.suggestion_card_body),
                                style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant,
                            )
                        }
                        Icon(
                            painterResource(R.drawable.senko_mark), null,
                            // style: exception (Brand marks and mascot: the Senko mark tilted beside the opt-in card, its drawn size)
                            Modifier.size(44.dp).rotate(-12f), tint = colors.primary.copy(alpha = 0.8f),
                        )
                    }
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s10), verticalAlignment = Alignment.CenterVertically) {
                        SenkoActionButton(
                            stringResource(R.string.suggestion_card_turn_on), Icons.Outlined.Notifications,
                            onClick = { persistDismissal(); turnOn() },
                            fillWidth = true, modifier = Modifier.weight(1f),
                        )
                        SenkoActionButton(
                            stringResource(R.string.suggestion_card_not_now), Icons.Outlined.Close,
                            onClick = { persistDismissal(); dismissed = true },
                            kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }
    }
}
