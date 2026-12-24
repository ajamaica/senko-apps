package com.usesenko.app.ui.scheduled

import android.content.Context
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.R
import com.usesenko.app.scheduled.ScheduledRepeatMode
import com.usesenko.app.scheduled.ScheduledTask
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.settings.kit.RowSwitch
import com.usesenko.app.ui.components.SenkoSectionEmpty
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsItem
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.settingsDividerInset
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.webhooks.WebhookGroups
import com.usesenko.app.ui.webhooks.WebhookListNotice
import java.text.DateFormatSymbols
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTone

private const val FALLBACK_TITLE_LENGTH = 40

@Composable
fun ScheduledTasksScreen(
    onBack: () -> Unit,
    onEditTask: (taskId: String?) -> Unit,
    onViewRuns: (taskId: String) -> Unit,
    onEditWebhook: (taskId: String?) -> Unit,
) {
    val context = LocalContext.current
    val model: ScheduledTasksViewModel = viewModel(factory = ScheduledTasksViewModel.factory(context))
    val tasks by model.tasks.collectAsState()
    var pendingDeletion by remember { mutableStateOf<ScheduledTask?>(null) }

    SettingsPage(
        title = stringResource(R.string.scheduled_tasks_title),
        onBack = onBack,
        actions = { SenkoCircleButton(Icons.Default.Add, stringResource(R.string.scheduled_task_new), { onEditTask(null) }) },
    ) {
        WebhookListNotice()
        if (tasks.isEmpty()) {
            EmptyTasks()
        } else {
            TaskList(
                tasks = tasks,
                onEdit = onEditTask,
                onRuns = onViewRuns,
                onDelete = { pendingDeletion = it },
                onEnabled = model::setEnabled,
            )
        }
        WebhookGroups(onEditWebhook)
    }

    pendingDeletion?.let { task ->
        val dismiss = { pendingDeletion = null }
        SenkoDialog(
            title = stringResource(R.string.scheduled_task_delete_title),
            text = stringResource(R.string.scheduled_task_delete_body, task.label),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, onClick = dismiss),
                SenkoDialogAction(stringResource(R.string.scheduled_task_delete_confirm), Icons.Outlined.Delete, SenkoActionKind.Destructive) {
                    model.delete(task.id)
                    pendingDeletion = null
                },
            ),
            onDismiss = dismiss,
        )
    }
}

@Composable
private fun EmptyTasks() {
    SenkoSectionEmpty(title = stringResource(R.string.scheduled_tasks_empty), icon = Icons.Outlined.Schedule)
}

@Composable
private fun TaskList(
    tasks: List<ScheduledTask>,
    onEdit: (String) -> Unit,
    onRuns: (String) -> Unit,
    onDelete: (ScheduledTask) -> Unit,
    onEnabled: (String, Boolean) -> Unit,
) {
    SettingsGroup {
        tasks.forEach { task ->
            key(task.id) {
                TaskRow(
                    task = task,
                    onEdit = { onEdit(task.id) },
                    onRuns = { onRuns(task.id) },
                    onDelete = { onDelete(task) },
                    onEnabled = { onEnabled(task.id, it) },
                )
            }
        }
    }
}

/** Tap edits; long press or a TalkBack action opens the same choices the menu offers. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun TaskRow(
    task: ScheduledTask,
    onEdit: () -> Unit,
    onRuns: () -> Unit,
    onDelete: () -> Unit,
    onEnabled: (Boolean) -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val title = task.label.ifBlank { clipText(task.prompt, FALLBACK_TITLE_LENGTH) }
    var menuOpen by remember { mutableStateOf(false) }
    val editLabel = stringResource(R.string.scheduled_task_menu_edit)
    val runsLabel = stringResource(R.string.scheduled_task_menu_runs)
    val deleteLabel = stringResource(R.string.scheduled_task_menu_delete)

    Box(Modifier.settingsDividerInset(SettingsMetrics.LabelInsetWithIcon)) {
        SettingsItem(
            userContent = true,
            title = title,
            subtitle = formatScheduleSummary(LocalContext.current, task, System.currentTimeMillis()),
            icon = Icons.Outlined.Schedule,
            iconTint = if (task.enabled) colors.onSurface else colors.onSurfaceVariant,
            modifier = Modifier
                .semantics {
                    customActions = listOf(
                        CustomAccessibilityAction(editLabel) { onEdit(); true },
                        CustomAccessibilityAction(runsLabel) { onRuns(); true },
                        CustomAccessibilityAction(deleteLabel) { onDelete(); true },
                    )
                }
                .combinedClickable(onClick = onEdit, onLongClick = { menuOpen = true }),
            trailing = { TaskSwitch(title, task.enabled, onEnabled) },
        )
        SenkoMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
            SenkoMenuItem(
                editLabel,
                onClick = { menuOpen = false; onEdit() },
                icon = Icons.Default.Edit,
            )
            SenkoMenuItem(
                runsLabel,
                onClick = { menuOpen = false; onRuns() },
                icon = Icons.Outlined.History,
            )
            SenkoMenuItem(
                deleteLabel,
                onClick = { menuOpen = false; onDelete() },
                icon = Icons.Default.Delete,
                tone = SenkoMenuTone.Destructive,
            )
        }
    }
}

/** [RowSwitch] gives up its own touch minimum, so this frame carries the target and the label. */
@Composable
private fun TaskSwitch(title: String, enabled: Boolean, onEnabled: (Boolean) -> Unit) {
    Box(
        Modifier
            .heightIn(min = SenkoControl.hitArea)
            .toggleable(value = enabled, role = Role.Switch, onValueChange = onEnabled)
            .semantics { contentDescription = title },
        contentAlignment = Alignment.Center,
    ) {
        RowSwitch(checked = enabled, onCheckedChange = null)
    }
}

internal fun formatScheduleSummary(context: Context, task: ScheduledTask, now: Long): String {
    val locale = Locale.getDefault()
    return scheduleSummary(task, now, locale, DateFormatSymbols(locale).shortWeekdays, context::getString) { date ->
        context.getString(R.string.scheduled_task_summary_next, date)
    }
}

/** The list row's second line. Strings arrive as functions so the rules run without a device. */
internal fun scheduleSummary(
    task: ScheduledTask,
    now: Long,
    locale: Locale,
    weekdays: Array<String>,
    text: (Int) -> String,
    nextLine: (String) -> String,
): String {
    val repeat = when (task.repeatMode) {
        ScheduledRepeatMode.ONCE -> text(R.string.scheduled_task_repeat_once)
        ScheduledRepeatMode.DAILY -> text(R.string.scheduled_task_repeat_daily)
        ScheduledRepeatMode.WEEKDAYS -> text(R.string.scheduled_task_repeat_weekdays)
        ScheduledRepeatMode.CUSTOM -> dayNames(task.customDays, weekdays).ifEmpty { text(R.string.scheduled_task_repeat_custom) }
    }
    val time = String.format(locale, "%02d:%02d", task.timeOfDayHour, task.timeOfDayMinute)
    val next = task.nextTriggerMs(now) ?: return "$repeat $time"
    return "$repeat $time · ${nextLine(SimpleDateFormat("MMM d HH:mm", locale).format(Date(next)))}"
}

/** Calendar day numbers run from 1 to 7. A corrupt stored value is skipped, not indexed. */
private fun dayNames(days: Set<Int>, weekdays: Array<String>): String =
    days.filter { it in Calendar.SUNDAY..Calendar.SATURDAY }.sorted()
        .mapNotNull(weekdays::getOrNull).joinToString(",")
