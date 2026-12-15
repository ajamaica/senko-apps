package com.usesenko.app.ui.scheduled

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.chat.ModelPickerSheet
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

@Composable
internal fun TaskEditorDestination(destination: TaskEditorDialog?, draft: TaskEditorDraft,
    access: TaskEditorAccess, close: () -> Unit) {
    when (destination) {
        null -> Unit
        TaskEditorDialog.SESSION -> {
            val options = rememberTaskOptions { access.sessions().map { it.id to it.title } }
            SenkoDialog(stringResource(R.string.scheduled_task_pick_session), null, listOf(cancel(close)), close) {
                TaskOptionList(options, R.string.scheduled_task_no_sessions) { id, title -> draft.chooseSession(id, title); close() }
            }
        }
        TaskEditorDialog.MESSAGE -> draft.sessionId?.let { sid -> key(sid) {
            val options = rememberTaskOptions { access.messages(sid).map { it.id to it.preview } }
            SenkoDialog(stringResource(R.string.scheduled_task_pick_message), null, listOf(cancel(close)), close) {
                TaskOptionList(options, R.string.scheduled_task_no_messages_in_session) { id, title -> draft.chooseMessage(id, title); close() }
            }
        } }
        TaskEditorDialog.START, TaskEditorDialog.END -> {
            val end = destination == TaskEditorDialog.END
            TaskDateDialog(if (end) draft.task.endDateMs else draft.task.startDateMs, close) { date ->
                draft.task = if (end) draft.task.copy(endDateMs = date) else draft.task.copy(startDateMs = date)
                close()
            }
        }
        TaskEditorDialog.MODEL -> access.providers()?.let { repository ->
            val config by repository.config.collectAsState()
            val current = TaskEditorDraft.parsedBinding(draft.task.modelBinding)
            val modelFallback = stringResource(R.string.scheduled_task_field_model)
            val groupFallback = stringResource(R.string.scheduled_task_model_group_fallback)
            val chooseEntry: (String) -> Unit = { id ->
                draft.chooseModel("entry", id, config.modelEntries.firstOrNull { it.id == id }?.model?.displayName ?: modelFallback)
                close()
            }
            ModelPickerSheet(groups = config.modelGroups, config = config, providerRepository = repository,
                selectedGroupId = if (current?.first == "group") current.second else
                    config.defaultPrimaryGroupId.takeIf { draft.task.modelBinding == null && draft.task.modelId == null },
                activeEntryId = current?.second?.takeIf { current.first == "entry" },
                defaultPrimaryGroupId = config.defaultPrimaryGroupId,
                onSelectGroup = { id ->
                    draft.chooseModel("group", id, config.modelGroups.firstOrNull { it.id == id }?.name ?: groupFallback); close()
                }, onSelectEntry = chooseEntry, onSelectGroupEntry = { _, id -> chooseEntry(id) }, onDismiss = close)
        }
    }
}

/** The chats or messages to pick from: null while they load. */
@Composable
private fun rememberTaskOptions(load: suspend () -> List<Pair<String, String>>): List<Pair<String, String>>? {
    var options by remember { mutableStateOf<List<Pair<String, String>>?>(null) }
    LaunchedEffect(Unit) { options = load() }
    return options
}

/** The option list inside a picking [SenkoDialog]: a spinner while it loads, [empty] when there is nothing. */
@Composable
private fun TaskOptionList(options: List<Pair<String, String>>?, empty: Int, choose: (String, String) -> Unit) {
    when {
        options == null -> Box(Modifier.fillMaxWidth().height(120.dp), contentAlignment = Alignment.Center) { SenkoSpinner() }
        options.isEmpty() -> Text(stringResource(empty), style = SenkoType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
        else -> LazyColumn(Modifier.heightIn(max = 360.dp).testTag("task.options")) {
            items(options, key = { it.first }) { (id, title) ->
                Text(title, Modifier.fillMaxWidth().clickable { choose(id, title) }.testTag("task.option.$id").padding(vertical = SenkoSpace.s16),
                    style = SenkoType.body, color = MaterialTheme.colorScheme.onSurface)
            }
        }
    }
}

/** A picking dialog's Cancel. */
@Composable
private fun cancel(close: () -> Unit) =
    SenkoDialogAction(stringResource(R.string.cancel), Icons.Outlined.Close, tag = "task.picker.cancel", onClick = close)

@OptIn(ExperimentalMaterial3Api::class)
// style: exception (System alerts, menus and lists: the system date picker)
@Composable private fun TaskDateDialog(initial: Long?, close: () -> Unit, choose: (Long) -> Unit) {
    val calendar = rememberDatePickerState(initialSelectedDateMillis = initial?.let { TaskEditorDraft.pickerDate(it) })
    DatePickerDialog(onDismissRequest = close, confirmButton = {
        SenkoActionButton(stringResource(R.string.ok), Icons.Outlined.Check, { calendar.selectedDateMillis?.let { choose(TaskEditorDraft.localDate(it)) } },
            size = SenkoActionSize.Compact, enabled = calendar.selectedDateMillis != null, modifier = Modifier.testTag("task.date.confirm"))
    }, dismissButton = {
        SenkoActionButton(stringResource(R.string.cancel), Icons.Outlined.Close, close, kind = SenkoActionKind.Secondary,
            size = SenkoActionSize.Compact, modifier = Modifier.testTag("task.date.cancel"))
    }) { DatePicker(calendar) }
}

@Composable
internal fun TaskRunFeedback(state: ScheduledTasksViewModel.RunNowState, clear: () -> Unit, open: (String) -> Unit) {
    val status = state.status
    val starting = status == ScheduledTasksViewModel.RunStatus.RUNNING
    val started = status == ScheduledTasksViewModel.RunStatus.STARTED
    val title = when { starting -> R.string.scheduled_task_run_now_starting
        started -> R.string.scheduled_task_run_now_started; else -> R.string.scheduled_task_run_now_failed }
    val body = when { starting -> R.string.scheduled_task_run_now_starting_body
        started -> R.string.scheduled_task_run_now_started_body; else -> R.string.scheduled_task_run_now_failed_body }
    val session = state.sessionId?.takeIf { started }
    val confirm = SenkoDialogAction(
        stringResource(if (session != null) R.string.scheduled_task_run_now_open_session
            else if (starting) R.string.scheduled_task_run_now_dismiss else R.string.ok),
        if (session != null) Icons.AutoMirrored.Outlined.OpenInNew else Icons.Outlined.Check, SenkoActionKind.Primary,
        tag = "task.feedback.confirm",
    ) { clear(); session?.let(open) }
    val dismiss = if (session != null) SenkoDialogAction(stringResource(R.string.scheduled_task_run_now_dismiss), Icons.Outlined.Close,
        tag = "task.feedback.dismiss", onClick = clear) else null
    SenkoDialog(title = stringResource(title), text = null, actions = listOfNotNull(dismiss, confirm), onDismiss = clear) {
        Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12)) {
            if (starting) SenkoSpinner()
            Text(stringResource(body), style = SenkoType.body, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}
