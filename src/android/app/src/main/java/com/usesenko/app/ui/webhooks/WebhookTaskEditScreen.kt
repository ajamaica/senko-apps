package com.usesenko.app.ui.webhooks

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.PowerSettingsNew
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.managed.SenkoSubscriptionSheet
import com.usesenko.app.suggestions.PERMISSION_PREFS
import com.usesenko.app.suggestions.SuggestionOptIn
import com.usesenko.app.ui.camera.findActivity
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.rememberSenkoConfirmation
import com.usesenko.app.ui.scheduled.FormSection
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.SwitchRow
import com.usesenko.app.ui.settings.kit.copySensitive
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.webhooks.WebhookEvent
import com.usesenko.app.webhooks.WebhookNotices
import com.usesenko.app.webhooks.WebhookOpenedStore
import com.usesenko.app.webhooks.WebhookRoute
import com.usesenko.app.webhooks.WebhookTap
import com.usesenko.app.webhooks.WebhookTask
import com.usesenko.app.webhooks.push.PushSetup
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

private const val SHOWN_EVENTS = 10

/** A made-up address that shows what a webhook looks like to someone without a subscription. */
private const val SAMPLE_URL = "https://api.senko.computer/hooks/Zk4t9QmX2vLr8aPwN3yB"

@Composable
fun WebhookTaskEditScreen(
    taskId: String?,
    onBack: () -> Unit,
    onOpenSession: (sessionId: String) -> Unit,
    onOpenRoute: (route: String) -> Unit,
) {
    val context = LocalContext.current
    val model: WebhookTasksViewModel = viewModel(factory = WebhookTasksViewModel.factory(context))
    val tasks by model.tasks.collectAsState()
    val access by model.access.collectAsState()
    val message by model.message.collectAsState()
    val busy by model.busy.collectAsState()
    val firstSave by model.firstSave.collectAsState()

    var storedId by rememberSaveable { mutableStateOf(taskId) }
    val task = tasks.firstOrNull { it.id == storedId }
    var name by rememberSaveable { mutableStateOf(task?.name.orEmpty()) }
    var prompt by rememberSaveable { mutableStateOf(task?.prompt.orEmpty()) }
    var enabled by rememberSaveable { mutableStateOf(task?.enabled ?: true) }
    var showPlans by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var resumes by remember { mutableIntStateOf(0) }
    val refresh: () -> Unit = { model.viewModelScope.launch { model.refresh() } }

    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) {
        resumes++
        refresh()
    }
    // A task that was deleted, here or from another screen, leaves nothing to edit.
    LaunchedEffect(storedId, task == null) { if (storedId != null && task == null) onBack() }

    val askForNotifications = rememberNotificationRequest()
    LaunchedEffect(firstSave) {
        val id = firstSave ?: return@LaunchedEffect
        storedId = id
        model.firstSaveHandled()
        askForNotifications()
        model.viewModelScope.launch { PushSetup.sync(context.applicationContext) }
    }

    val subscriber = access == WebhookTasksViewModel.Access.Subscriber
    val mayChange = access != WebhookTasksViewModel.Access.Loading && access != WebhookTasksViewModel.Access.NoSubscription

    SettingsPage(
        title = stringResource(if (storedId == null) R.string.webhook_add else R.string.webhooks_title),
        onBack = onBack,
    ) {
        if (subscriber) NotificationsOffNotice()
        FieldColumn {
            SenkoField(
                stringResource(R.string.mcp_form_name), name, { name = it.take(WebhookTasksViewModel.MAX_NAME) },
                enabled = !busy, testTag = "webhook.name",
            )
            SenkoField(
                stringResource(R.string.scheduled_task_field_prompt), prompt, { prompt = it },
                placeholder = stringResource(R.string.scheduled_task_field_prompt_hint),
                singleLine = false, minLines = 4, enabled = !busy, testTag = "webhook.prompt",
            )
        }
        SettingsGroup {
            SwitchRow(
                stringResource(R.string.enabled), enabled, { enabled = it },
                icon = Icons.Outlined.PowerSettingsNew, enabled = !busy,
            )
        }
        FieldColumn {
            UrlSection(model, task, busy, onPlans = { showPlans = true })
            // Without a subscription the address section already says so.
            val said = message.takeUnless {
                it == R.string.webhook_needs_subscription && access == WebhookTasksViewModel.Access.NoSubscription
            }
            (said ?: accessLine(access))?.let {
                Text(stringResource(it), style = SenkoType.footnote, color = MaterialTheme.colorScheme.error)
            }
            SenkoActionButton(
                stringResource(R.string.save), Icons.Default.Check,
                {
                    model.viewModelScope.launch {
                        val saved = model.save(task, name, prompt, enabled)
                        // The save that makes the task runnable stays, so the address can be copied.
                        // Not after Back: the save still lands, but this screen is already gone.
                        if (isActive && saved != null && model.firstSave.value == null) onBack()
                    }
                },
                enabled = mayChange && !busy && name.isNotBlank() && prompt.isNotBlank(),
                fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("webhook.save"),
            )
            if (task != null) {
                SenkoActionButton(
                    stringResource(R.string.delete), Icons.Default.Delete, { deleting = true },
                    kind = SenkoActionKind.Destructive, enabled = !busy,
                    fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("webhook.delete"),
                )
            }
        }
        if (task != null && mayChange) {
            RecentEvents(model, task, access, resumes, onOpenSession, onOpenRoute, refresh)
        }
    }

    if (deleting && task != null) {
        ConfirmDeletion(
            onConfirm = { model.viewModelScope.launch { model.delete(task) } },
            onDismiss = { deleting = false },
        )
    }
    if (showPlans) {
        SenkoSubscriptionSheet(onDismiss = {
            showPlans = false
            refresh()
        })
    }
}

@Composable
private fun FieldColumn(content: @Composable ColumnScope.() -> Unit) = Column(
    Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s16).padding(top = SenkoSpace.s16),
    verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16),
    content = content,
)

@Composable
internal fun UrlSection(model: WebhookTasksViewModel, task: WebhookTask?, busy: Boolean, onPlans: () -> Unit) {
    val context = LocalContext.current
    val access by model.access.collectAsState()
    val gone by model.gone.collectAsState()
    val readable by model.readable.collectAsState()
    var confirming by remember { mutableStateOf(false) }

    // Offline with no word yet on this account: nothing about the address is shown.
    val unknown = task != null && !readable && (access == WebhookTasksViewModel.Access.Offline ||
        access == WebhookTasksViewModel.Access.Unavailable)
    val shown = task != null && model.showsUrl(task, gone)
    if (!unknown) FormSection(R.string.webhook_url_label) {
        when {
            access == WebhookTasksViewModel.Access.Loading -> SenkoSpinner()
            access == WebhookTasksViewModel.Access.NoSubscription -> {
                SampleUrl()
                Text(stringResource(R.string.webhook_needs_subscription), style = SenkoType.body)
                SenkoActionButton(
                    stringResource(R.string.webhook_see_plans), ImageVector.vectorResource(R.drawable.senko_mark), onPlans,
                    kind = SenkoActionKind.Secondary, emberIcon = true,
                    fillWidth = true, modifier = Modifier.fillMaxWidth(),
                )
            }
            task == null -> Text(
                stringResource(R.string.webhook_save_for_url), style = SenkoType.body,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            else -> {
                if (shown) {
                    UrlText(task.url)
                    // "Copied" belongs to the address it was tapped on: a new address starts without it.
                    val copied = key(task.url) { rememberSenkoConfirmation(stringResource(R.string.image_copied_toast)) }
                    SenkoActionButton(
                        stringResource(R.string.webhook_copy_url), Icons.Outlined.ContentCopy,
                        {
                            // The address is all it takes to post to the webhook.
                            if (context.copySensitive(task.url)) copied.confirm()
                        },
                        kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.fillMaxWidth(),
                        confirmation = copied,
                    )
                }
                SenkoActionButton(
                    stringResource(R.string.webhook_regenerate), Icons.Outlined.Refresh, { confirming = true },
                    kind = SenkoActionKind.Secondary, enabled = !busy,
                    fillWidth = true, modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }

    if (confirming && task != null) {
        val dismiss = { confirming = false }
        SenkoDialog(
            title = stringResource(R.string.webhook_regenerate_title),
            text = stringResource(R.string.webhook_regenerate_body),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = dismiss),
                SenkoDialogAction(stringResource(R.string.webhook_regenerate), Icons.Outlined.Refresh, SenkoActionKind.Destructive) {
                    dismiss()
                    model.viewModelScope.launch { model.regenerate(task) }
                },
            ),
            onDismiss = dismiss,
        )
    }
}

@Composable
private fun UrlText(url: String, modifier: Modifier = Modifier) {
    Text(
        url,
        modifier = modifier.fillMaxWidth(),
        style = SenkoType.footnote.copy(fontFamily = FontFamily.Monospace, textDirection = TextDirection.Ltr),
        maxLines = 1,
        overflow = TextOverflow.MiddleEllipsis,
    )
}

/** Blurred where the system can blur, bulleted where it cannot; never read out. */
@Composable
private fun SampleUrl() {
    val hidden = Modifier.clearAndSetSemantics {}
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        UrlText(SAMPLE_URL, hidden.blur(SenkoSpace.s6))
    } else {
        val path = "/hooks/"
        val secret = SAMPLE_URL.substringAfter(path)
        UrlText(SAMPLE_URL.substringBefore(path) + path + "•".repeat(secret.length), hidden)
    }
}

/** Only the time of an event and whether it was opened; nothing of what was sent. */
@Composable
private fun RecentEvents(
    model: WebhookTasksViewModel,
    task: WebhookTask,
    access: WebhookTasksViewModel.Access,
    resumes: Int,
    onOpenSession: (String) -> Unit,
    onOpenRoute: (String) -> Unit,
    refresh: () -> Unit,
) {
    val context = LocalContext.current
    val events by model.events.collectAsState()
    val failed by model.eventsFailed.collectAsState()
    val scope = rememberCoroutineScope()
    val store = remember { WebhookOpenedStore(context) }
    var notice by remember { mutableStateOf<WebhookNotices.Kind?>(null) }
    var retries by remember { mutableIntStateOf(0) }

    LaunchedEffect(task.webhookId, access, resumes, retries) { model.loadEvents(task) }
    val opened = remember(events, resumes) { events.filter { store.sessionId(it.id) != null }.map { it.id }.toSet() }
    val open: (WebhookEvent) -> Unit = { event ->
        scope.launch {
            when (val route = WebhookTap.resolve(context, task.webhookId, event.id, trusted = true)) {
                is WebhookRoute.Session -> onOpenSession(route.sessionId)
                is WebhookRoute.Draft -> onOpenRoute(route.route)
                is WebhookRoute.Notice -> notice = route.kind
                WebhookRoute.Ignore -> Unit
            }
        }
    }

    notice?.let { NoticeBanner(it) { notice = null } }
    if (events.isEmpty() && !failed) return
    val hidden = events.size - SHOWN_EVENTS
    SettingsGroup(
        header = stringResource(R.string.webhook_recent_events),
        footer = if (hidden > 0) pluralStringResource(R.plurals.webhook_more_events, hidden, hidden) else null,
    ) {
        if (failed) {
            SettingsItem(title = stringResource(R.string.webhook_events_failed))
            SettingsItem(
                title = stringResource(R.string.retry), icon = Icons.Outlined.Refresh,
                onClick = { retries++; refresh() },
            )
        }
        events.take(SHOWN_EVENTS).forEach { event ->
            SettingsItem(
                title = DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(event.receivedAtMs)),
                subtitle = stringResource(
                    if (event.id in opened) R.string.webhook_event_opened else R.string.webhook_event_unopened,
                ),
                icon = Icons.Outlined.Bolt,
                onClick = { open(event) },
                showChevron = true,
            )
        }
    }
}

/** Asks for notification access once, where the system still shows the question. */
@Composable
private fun rememberNotificationRequest(): () -> Unit {
    val context = LocalContext.current
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    return {
        val permission = Manifest.permission.POST_NOTIFICATIONS
        val canAsk = Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, permission) != PackageManager.PERMISSION_GRANTED
        val asked = context.getSharedPreferences(PERMISSION_PREFS, Context.MODE_PRIVATE)
        val step = SuggestionOptIn.permissionStep(
            notificationsOn = NotificationManagerCompat.from(context).areNotificationsEnabled(),
            canAsk = canAsk,
            askedBefore = asked.getBoolean(permission, false),
            rationale = canAsk && context.findActivity()
                ?.let { ActivityCompat.shouldShowRequestPermissionRationale(it, permission) } == true,
        )
        if (step == SuggestionOptIn.PermissionStep.ASK) {
            asked.edit().putBoolean(permission, true).apply()
            launcher.launch(permission)
        }
    }
}
