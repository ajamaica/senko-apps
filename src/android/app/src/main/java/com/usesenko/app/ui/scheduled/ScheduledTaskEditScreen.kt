package com.usesenko.app.ui.scheduled

import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.annotation.StringRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TimeInput
import androidx.compose.material3.TimePickerState
import androidx.compose.material3.rememberTimePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import com.usesenko.app.scheduled.ScheduledRepeatMode
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSegmented
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoSpace
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.text.DateFormatSymbols
import java.util.Date

private val MONDAY_FIRST_DAYS = listOf(2, 3, 4, 5, 6, 7, 1)

@Composable
fun ScheduledTaskEditScreen(taskId: String?, onBack: () -> Unit, onOpenSession: (sessionId: String) -> Unit) {
    val context = LocalContext.current
    val vm: ScheduledTasksViewModel = androidx.lifecycle.viewmodel.compose.viewModel(factory = ScheduledTasksViewModel.factory(context))
    val access = remember(vm) { TaskEditorAccess.from(vm) }
    val running by vm.runNowState.collectAsState()
    NativeTaskEditor(taskId, access, running, onBack, onOpenSession)
}

internal enum class TaskEditorDialog { SESSION, MESSAGE, MODEL, START, END }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NativeTaskEditor(taskId: String?, access: TaskEditorAccess,
    running: ScheduledTasksViewModel.RunNowState?, onBack: () -> Unit, onOpenSession: (String) -> Unit) {
    var draft by remember(taskId) { mutableStateOf(if (taskId == null) TaskEditorDraft.fresh(TaskEditorPrefill.take()) else null) }
    var dialog by remember(taskId) { mutableStateOf<TaskEditorDialog?>(null) }
    var saving by remember(taskId) { mutableStateOf(false) }
    var failure by remember(taskId) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    LaunchedEffect(taskId, access) {
        if (taskId != null) {
            draft = access.draft(taskId)
            if (draft == null) onBack()
        }
    }
    val save: (TaskEditorDraft) -> Unit = { edit ->
        if (!saving) {
            saving = true
            scope.launch {
                try {
                    access.save(edit.submission(access.models()), taskId == null)
                    onBack()
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (error: Exception) {
                    failure = error.localizedMessage.orEmpty()
                } finally {
                    saving = false
                }
            }
        }
    }

    Scaffold(topBar = {
        SenkoNavigationBar(
            title = { Text(stringResource(if (taskId == null) R.string.scheduled_task_new else R.string.scheduled_task_edit)) },
            navigationIcon = { SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.back), onBack) },
        )
    }) { insets ->
        val edit = draft
        if (edit == null) {
            Box(Modifier.fillMaxSize().padding(insets), contentAlignment = Alignment.Center) { SenkoSpinner() }
        } else key(edit) {
            val time = rememberTimePickerState(edit.task.timeOfDayHour, edit.task.timeOfDayMinute, true)
            LaunchedEffect(time.hour, time.minute) {
                edit.task = edit.task.copy(timeOfDayHour = time.hour, timeOfDayMinute = time.minute)
            }
            Column(
                Modifier.fillMaxSize().padding(insets).imePadding().verticalScroll(rememberScrollState()).padding(SenkoSpace.s16),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s20),
            ) {
                SenkoField(
                    stringResource(R.string.scheduled_task_field_label), edit.task.label,
                    { edit.task = edit.task.copy(label = it) }, testTag = "task.label",
                )
                TargetSection(edit) { dialog = it }
                ScheduleSection(edit, time)
                ActiveWindowSection(edit) { dialog = it }
                PromptSection(edit, modelsAvailable = access.providers() != null) { dialog = it }
                HorizontalDivider()
                EditorActions(
                    edit = edit,
                    stored = taskId,
                    saving = saving,
                    canRun = running?.status != ScheduledTasksViewModel.RunStatus.RUNNING,
                    onRun = { access.run(edit.submission(access.models())) },
                    onSave = { save(edit) },
                    onDelete = { id ->
                        access.delete(id)
                        onBack()
                    },
                )
            }
            TaskEditorDestination(dialog, edit, access) { dialog = null }
        }
    }

    running?.let { TaskRunFeedback(it, access.clearRun, onOpenSession) }
    failure?.let { message ->
        // No title: the message is the whole answer, as before.
        SenkoDialog(
            title = null, text = stringResource(R.string.memory_save_error, message),
            actions = listOf(SenkoDialogAction(stringResource(R.string.ok), Icons.Default.Check, SenkoActionKind.Primary) { failure = null }),
            onDismiss = { failure = null },
        )
    }
}

@Composable
private fun TargetSection(edit: TaskEditorDraft, pick: (TaskEditorDialog) -> Unit) {
    FormSection(R.string.scheduled_task_field_target) {
        TaskChoices(
            name = "target",
            selected = edit.target,
            options = listOf(
                TaskTarget.NEW to R.string.scheduled_task_target_new,
                TaskTarget.FOLLOW_UP to R.string.scheduled_task_target_followup,
                TaskTarget.RERUN to R.string.scheduled_task_target_rerun,
            ),
            onChoose = edit::changeTarget,
        )
        if (edit.target != TaskTarget.NEW) {
            SenkoField(
                stringResource(R.string.scheduled_task_field_session), edit.sessionTitle ?: stringResource(R.string.scheduled_task_pick_session),
                {}, readOnly = true, testTag = "task.session",
                onClick = { pick(TaskEditorDialog.SESSION) },
                trailing = pickerClear("session", R.string.scheduled_task_field_session, null),
            )
        }
        if (edit.target == TaskTarget.RERUN) {
            SenkoField(
                stringResource(R.string.scheduled_task_field_message), edit.messageTitle ?: stringResource(R.string.scheduled_task_pick_message),
                {}, readOnly = true, enabled = edit.sessionId != null, testTag = "task.message",
                onClick = { pick(TaskEditorDialog.MESSAGE) },
                trailing = pickerClear("message", R.string.scheduled_task_field_message, null),
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun ScheduleSection(edit: TaskEditorDraft, time: TimePickerState) {
    FormSection(R.string.scheduled_task_field_time) { TimeInput(time, Modifier.testTag("task.time")) }
    FormSection(R.string.scheduled_task_field_repeat) {
        TaskChoices(
            name = "repeat",
            selected = edit.task.repeatMode,
            options = listOf(
                ScheduledRepeatMode.ONCE to R.string.scheduled_task_repeat_once,
                ScheduledRepeatMode.DAILY to R.string.scheduled_task_repeat_daily,
                ScheduledRepeatMode.WEEKDAYS to R.string.scheduled_task_repeat_weekdays,
                ScheduledRepeatMode.CUSTOM to R.string.scheduled_task_repeat_custom,
            ),
            onChoose = { edit.task = edit.task.copy(repeatMode = it) },
        )
        if (edit.task.repeatMode == ScheduledRepeatMode.CUSTOM) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
                MONDAY_FIRST_DAYS.forEach { day ->
                    val days = edit.task.customDays
                    SenkoChip(
                        DateFormatSymbols.getInstance().shortWeekdays[day], null, selected = day in days,
                        onClick = { edit.task = edit.task.copy(customDays = if (day in days) days - day else days + day) },
                        modifier = Modifier.testTag("task.day.$day"), value = true,
                    )
                }
            }
        }
    }
}

@Composable
private fun ActiveWindowSection(edit: TaskEditorDraft, pick: (TaskEditorDialog) -> Unit) {
    @Composable
    fun Bound(name: String, @StringRes label: Int, value: Long?, dialog: TaskEditorDialog, clear: () -> Unit) {
        SenkoField(
            stringResource(label),
            value?.let { DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date(it)) } ?: stringResource(R.string.scheduled_task_date_any),
            {}, readOnly = true, testTag = "task.$name",
            onClick = { pick(dialog) },
            trailing = pickerClear(name, label, clear.takeIf { value != null }),
        )
    }
    FormSection(R.string.scheduled_task_field_active_window) {
        Bound("start", R.string.scheduled_task_field_start_date, edit.task.startDateMs, TaskEditorDialog.START) {
            edit.task = edit.task.copy(startDateMs = null)
        }
        Bound("end", R.string.scheduled_task_field_end_date, edit.task.endDateMs, TaskEditorDialog.END) {
            edit.task = edit.task.copy(endDateMs = null)
        }
    }
}

@Composable
private fun PromptSection(edit: TaskEditorDraft, modelsAvailable: Boolean, pick: (TaskEditorDialog) -> Unit) {
    if (edit.needsPrompt) {
        SenkoField(
            stringResource(R.string.scheduled_task_field_prompt), edit.task.prompt,
            { edit.task = edit.task.copy(prompt = it) },
            placeholder = stringResource(R.string.scheduled_task_field_prompt_hint),
            singleLine = false, minLines = 4, testTag = "task.prompt",
        )
    } else {
        Text(stringResource(R.string.scheduled_task_rerun_note), style = MaterialTheme.typography.bodySmall)
    }
    val hasModel = edit.task.modelBinding != null || edit.task.modelId != null
    SenkoField(
        stringResource(R.string.scheduled_task_field_model), edit.modelTitle ?: stringResource(R.string.scheduled_task_model_default),
        {}, readOnly = true, enabled = modelsAvailable, testTag = "task.model",
        onClick = { pick(TaskEditorDialog.MODEL) },
        trailing = pickerClear("model", R.string.scheduled_task_field_model, if (hasModel) ({ edit.chooseModel(null, null, null) }) else null),
    )
}

@Composable
private fun EditorActions(
    edit: TaskEditorDraft,
    stored: String?,
    saving: Boolean,
    canRun: Boolean,
    onRun: () -> Unit,
    onSave: () -> Unit,
    onDelete: (String) -> Unit,
) {
    SenkoActionButton(
        stringResource(R.string.scheduled_task_run_now), Icons.Default.PlayArrow, onRun, kind = SenkoActionKind.Secondary,
        enabled = edit.ready && !saving && canRun, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("task.run"),
    )
    SenkoActionButton(
        stringResource(R.string.scheduled_task_save), Icons.Default.Check, onSave,
        enabled = edit.ready && !saving, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("task.save"),
    )
    if (stored != null) {
        SenkoActionButton(
            stringResource(R.string.scheduled_task_delete), Icons.Default.Delete, { onDelete(stored) }, kind = SenkoActionKind.Destructive,
            enabled = !saving, fillWidth = true, modifier = Modifier.fillMaxWidth().testTag("task.delete"),
        )
    }
}

@Composable
internal fun FormSection(@StringRes title: Int, content: @Composable ColumnScope.() -> Unit) = Column(
    verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
) {
    Text(stringResource(title), style = MaterialTheme.typography.titleSmall)
    content()
}

/** Two to four exclusive choices; each segment keeps its `task.<name>.<option>` tag. */
@Composable
private fun <T> TaskChoices(name: String, selected: T, options: List<Pair<T, Int>>, onChoose: (T) -> Unit) {
    SenkoSegmented(options.map { (option, label) -> option to stringResource(label) }, selected, onChoose,
        optionTag = { option -> "task.$name.$option" })
}

/** The picker field's clear button: it clears the value without opening the picker. */
@Composable
private fun pickerClear(name: String, @StringRes label: Int, onClear: (() -> Unit)?): (@Composable () -> Unit)? = onClear?.let { clear ->
    {
        SenkoIconButton(Icons.Default.Close, stringResource(R.string.mcp_form_env_clear) + " " + stringResource(label), clear,
            selected = null, modifier = Modifier.testTag("task.clear.$name"))
    }
}
