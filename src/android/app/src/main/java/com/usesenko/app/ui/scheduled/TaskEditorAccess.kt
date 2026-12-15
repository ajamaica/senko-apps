package com.usesenko.app.ui.scheduled

import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.scheduled.ScheduledTask

/** The editor submits effects through the existing view model. */
internal class TaskEditorAccess(
    val load: suspend (String) -> ScheduledTask?,
    val sessions: suspend () -> List<ScheduledTasksViewModel.SessionOption>,
    val messages: suspend (String) -> List<ScheduledTasksViewModel.MessageOption>,
    val models: () -> List<ScheduledTasksViewModel.ModelOption>,
    val describe: (String?) -> String?,
    val providers: () -> ProviderRepository?,
    val save: suspend (ScheduledTask, Boolean) -> Unit,
    val delete: (String) -> Unit,
    val run: (ScheduledTask) -> Unit,
    val clearRun: () -> Unit,
) {
    suspend fun draft(id: String): TaskEditorDraft? {
        val stored = load(id) ?: return null
        return TaskEditorDraft(stored).apply {
            if (stored.modelBinding == null && stored.modelId != null) {
                val legacy = models().firstOrNull { it.modelId == stored.modelId }
                if (legacy != null) chooseModel("entry", legacy.entryId, legacy.displayName)
                else modelTitle = stored.modelId
            } else modelTitle = describe(stored.modelBinding)
            sessionId?.let { sid ->
                sessionTitle = sessions().firstOrNull { it.id == sid }?.title
                messageId?.let { mid -> messageTitle = messages(sid).firstOrNull { it.id == mid }?.preview }
            }
        }
    }
    companion object {
        fun from(vm: ScheduledTasksViewModel) = TaskEditorAccess(vm::get, { vm.listSessions() }, vm::listUserMessages,
            vm::listModels, vm::describeBinding, { vm.providerRepository },
            { task, fresh -> vm.upsert(task, fresh); Unit }, vm::delete, vm::runNow, vm::clearRunNowState)
    }
}
