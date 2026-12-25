package com.usesenko.app.ui.webhooks

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.NotificationsOff
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.core.app.NotificationManagerCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.suggestions.SuggestionOptInActions
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoBanner
import com.usesenko.app.ui.components.SenkoBannerAction
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.webhooks.RemoteWebhook
import com.usesenko.app.webhooks.WebhookNotices
import com.usesenko.app.webhooks.WebhookTask
import com.usesenko.app.webhooks.push.PushSetup
import kotlinx.coroutines.launch

/** The webhook part of Scheduled tasks: the tasks on this phone, and webhooks that still need a prompt here. */
@Composable
internal fun WebhookGroups(onEdit: (taskId: String?) -> Unit) {
    val context = LocalContext.current
    val model: WebhookTasksViewModel = viewModel(factory = WebhookTasksViewModel.factory(context))
    val tasks by model.tasks.collectAsState()
    val orphans by model.orphans.collectAsState()
    val access by model.access.collectAsState()
    val message by model.message.collectAsState()
    val busy by model.busy.collectAsState()
    var deleting by remember { mutableStateOf<RemoteWebhook?>(null) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle

    // Read here, not in a row, so another account signing in redraws the rows.
    val foreign = tasks.filter(model::foreign).map { it.id }.toSet()

    LaunchedEffect(model) { model.watch() }

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { model.viewModelScope.launch { model.refresh() } }

    if (access == WebhookTasksViewModel.Access.Subscriber) NotificationsOffNotice()
    SettingsGroup(
        header = stringResource(R.string.webhooks_title),
        footer = (message ?: accessLine(access))?.let { stringResource(it) },
    ) {
        tasks.forEach { task ->
            key(task.id) {
                SettingsItem(
                    title = task.name,
                    subtitle = stringResource(taskLine(task, task.id in foreign)),
                    icon = Icons.Outlined.Link,
                    onClick = { onEdit(task.id) },
                    showChevron = true,
                    userContent = true,
                )
            }
        }
        SettingsItem(title = stringResource(R.string.webhook_add), icon = Icons.Default.Add, onClick = { onEdit(null) })
    }

    if (orphans.isNotEmpty()) {
        SettingsGroup(header = stringResource(R.string.webhook_needs_prompt)) {
            orphans.forEach { webhook ->
                key(webhook.id) {
                    OrphanRow(
                        webhook, busy,
                        onAdopt = {
                            model.viewModelScope.launch {
                                val task = model.adopt(webhook) ?: return@launch
                                // The reply may land after the person has moved on.
                                if (lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) onEdit(task.id)
                            }
                        },
                        onDelete = { deleting = webhook },
                    )
                }
            }
        }
    }

    deleting?.let { webhook ->
        ConfirmDeletion(
            onConfirm = { model.viewModelScope.launch { model.deleteOrphan(webhook) } },
            onDismiss = { deleting = null },
        )
    }
}

/** What a task's row says. Without a prompt it cannot run, whatever else is true of it. */
@StringRes
internal fun taskLine(task: WebhookTask, foreign: Boolean): Int = when {
    task.prompt.isBlank() -> R.string.webhook_needs_prompt
    // Another account's change is never sent from here, so it is not said to be waiting.
    task.needsSync && !foreign -> R.string.webhook_waiting_sync
    task.enabled -> R.string.common_on
    else -> R.string.common_off
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun OrphanRow(webhook: RemoteWebhook, busy: Boolean, onAdopt: () -> Unit, onDelete: () -> Unit) {
    Column {
        SettingsItem(title = webhook.name, icon = Icons.Outlined.Link, userContent = true)
        FlowRow(
            Modifier.fillMaxWidth().padding(
                start = SettingsMetrics.RowHorizontalPadding, end = SettingsMetrics.RowHorizontalPadding,
                bottom = SenkoSpace.s10,
            ),
            horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
        ) {
            SenkoActionButton(
                stringResource(R.string.webhook_add_prompt), Icons.Outlined.Edit, onAdopt,
                kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = !busy,
            )
            SenkoActionButton(
                stringResource(R.string.delete), Icons.Outlined.Delete, onDelete,
                kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact, enabled = !busy,
            )
        }
    }
}

@Composable
internal fun ConfirmDeletion(onConfirm: () -> Unit, onDismiss: () -> Unit) {
    SenkoDialog(
        title = stringResource(R.string.webhook_delete_title),
        text = stringResource(R.string.webhook_delete_body),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = onDismiss),
            SenkoDialogAction(stringResource(R.string.delete), Icons.Outlined.Delete, SenkoActionKind.Destructive) {
                onDismiss()
                onConfirm()
            },
        ),
        onDismiss = onDismiss,
    )
}

/** What the server's last answer means for changing a webhook; null when nothing stands in the way. */
@StringRes
internal fun accessLine(access: WebhookTasksViewModel.Access): Int? = when (access) {
    WebhookTasksViewModel.Access.Offline -> R.string.webhook_offline
    WebhookTasksViewModel.Access.Unavailable -> R.string.webhook_change_failed
    else -> null
}

/** Why events will not show as notifications; null when they will. */
@StringRes
internal fun notificationsLine(available: Boolean, allowed: Boolean): Int? = when {
    !available -> R.string.webhook_notifications_unavailable
    !allowed -> R.string.webhook_notifications_off
    else -> null
}

/** Says when events will not show as notifications. The button is there only when the person can change that. */
@Composable
internal fun NotificationsOffNotice() {
    val context = LocalContext.current
    fun allowed() = NotificationManagerCompat.from(context).areNotificationsEnabled()
    var on by remember { mutableStateOf(allowed()) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { on = allowed() }
    val line = notificationsLine(PushSetup.available, on) ?: return
    SettingsGroup {
        Column {
            SettingsItem(title = stringResource(line), icon = Icons.Outlined.NotificationsOff)
            if (PushSetup.available) {
                SenkoActionButton(
                    stringResource(R.string.mic_permission_open_settings), Icons.Outlined.Settings,
                    { SuggestionOptInActions.openNotificationSettings(context) },
                    modifier = Modifier.padding(start = SettingsMetrics.RowHorizontalPadding, bottom = SenkoSpace.s10),
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact,
                )
            }
        }
    }
}

/** The list's banner for an event that did not run. */
@Composable
internal fun WebhookListNotice() {
    val pending by WebhookNotices.pending.collectAsState()
    var shown by rememberSaveable { mutableStateOf<WebhookNotices.Kind?>(null) }
    LaunchedEffect(pending) { if (pending != null) shown = WebhookNotices.take() ?: shown }
    shown?.let { NoticeBanner(it) { shown = null } }
}

// style: exception (Style composition: a SenkoBanner with the event's wording and a close action)
@Composable
internal fun NoticeBanner(kind: WebhookNotices.Kind, onDismiss: () -> Unit) {
    val text = stringResource(
        when (kind) {
            WebhookNotices.Kind.OFFLINE -> R.string.webhook_notice_offline
            WebhookNotices.Kind.SIGNED_OUT -> R.string.webhook_notice_signed_out
            WebhookNotices.Kind.EXPIRED -> R.string.webhook_notice_expired
            WebhookNotices.Kind.TURNED_OFF -> R.string.webhook_notice_off
            WebhookNotices.Kind.NEEDS_PROMPT -> R.string.webhook_notice_no_prompt
        },
    )
    SenkoBanner(text, icon = { Icon(Icons.Outlined.Info, null) }, tag = "webhooks.notice", wrapLines = 4) {
        SenkoBannerAction(stringResource(R.string.common_close), Icons.Outlined.Close, true, "webhooks.notice.close", onDismiss)
    }
}
