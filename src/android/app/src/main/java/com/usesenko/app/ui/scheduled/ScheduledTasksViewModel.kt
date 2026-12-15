package com.usesenko.app.ui.scheduled

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.scheduled.ScheduledAgentRunner
import com.usesenko.app.scheduled.ScheduledTask
import com.usesenko.app.scheduled.ScheduledTaskManager
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.CoroutineContext

private const val TAG = "ScheduledTasks"
private const val PREVIEW_LIMIT = 80

/**
 * State for the scheduled task screens. Each destination owns its own instance.
 *
 * A notification tap can restore these screens in a process whose Application never
 * finished starting, so repositories are only reached through [chats] and
 * [providerRepository], which are null until the app is ready.
 */
class ScheduledTasksViewModel(private val appContext: Context) : ViewModel() {
    data class SessionOption(val id: String, val title: String, val updatedAt: Long)
    data class MessageOption(val id: String, val preview: String, val createdAt: Long)
    data class ModelOption(val entryId: String, val modelId: String, val displayName: String, val providerLabel: String)
    enum class RunStatus { RUNNING, STARTED, FAILED }
    data class RunNowState(val taskId: String, val status: RunStatus, val sessionId: String? = null)

    private val manager = ScheduledTaskManager(appContext)
    private val launcher = RunNowLauncher(viewModelScope, Dispatchers.IO) { task ->
        ScheduledAgentRunner.run(appContext, task, waitForCompletion = false)
    }

    private val app get() = appContext as? SenkoApp
    private val chats: ChatRepository? get() = app?.chatRepositoryOrNull
    val providerRepository: ProviderRepository? get() = app?.providerRepositoryOrNull

    val tasks: StateFlow<List<ScheduledTask>> = manager.store().observe()
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    val runNowState: StateFlow<RunNowState?> = launcher.state

    suspend fun listSessions(limit: Int = 100): List<SessionOption> = withContext(Dispatchers.IO) {
        val repository = chats ?: return@withContext emptyList()
        val untitled = LocaleWrap.wrap(appContext).getString(R.string.chat_title_pill_session_default)
        repository.querySessionsMeta(sessionIds = null, keywords = null, limit = limit, startMs = null, endMs = null)
            .map { SessionOption(it.id, it.title?.takeIf(String::isNotBlank) ?: untitled, it.lastActive) }
    }

    suspend fun listUserMessages(sessionId: String): List<MessageOption> = withContext(Dispatchers.IO) {
        val repository = chats ?: return@withContext emptyList()
        val empty = LocaleWrap.wrap(appContext).getString(R.string.scheduled_task_message_empty)
        repository.loadMessages(sessionId).filter { it.role == "user" }
            .map { MessageOption(it.id, messagePreview(it.partsJson).ifBlank { empty }, it.createdAt) }
    }

    fun describeBinding(json: String?): String? {
        val repository = providerRepository ?: return null
        return bindingName(json, { repository.group(it)?.name }) { id ->
            repository.config.value.modelEntries.firstOrNull { it.id == id }?.model?.displayName
        }
    }

    fun listModels(): List<ModelOption> {
        val repository = providerRepository ?: return emptyList()
        return repository.allVisibleEntries().mapNotNull { entry ->
            repository.instance(entry.providerInstanceId)?.let { instance ->
                ModelOption(entry.id, entry.baseModel.id, entry.model.displayName, instance.label.ifEmpty { entry.model.provider })
            }
        }
    }

    fun setEnabled(taskId: String, enabled: Boolean) = store(taskId) { manager.setEnabled(taskId, enabled) }

    fun delete(taskId: String) = store(taskId) { manager.delete(taskId) }

    suspend fun get(taskId: String): ScheduledTask? = withContext(Dispatchers.IO) { manager.get(taskId) }

    suspend fun upsert(task: ScheduledTask, isNew: Boolean): ScheduledTask = withContext(Dispatchers.IO) {
        if (isNew) manager.create(task) else manager.update(task)
    }

    /** Fires the task now and leaves its schedule alone. The chat keeps running afterwards. */
    fun runNow(task: ScheduledTask) = launcher.start(task)

    fun clearRunNowState() = launcher.clear()

    // The editor leaves as soon as it calls delete, so the write must outlive this instance.
    private fun store(taskId: String, write: () -> Unit) {
        viewModelScope.launch(Dispatchers.IO + NonCancellable) {
            try {
                write()
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (error: Exception) {
                AppLogger.error(TAG, "Could not update task $taskId: ${error.javaClass.simpleName}")
            }
        }
    }

    companion object {
        fun factory(context: Context): ViewModelProvider.Factory = viewModelFactory {
            initializer { ScheduledTasksViewModel(context.applicationContext) }
        }
    }
}

/**
 * Starts one run at a time. The guard is taken before the coroutine starts, so a second
 * tap cannot get past it, and it stays held if the feedback dialog is dismissed early.
 * The dispatch is short and the user asked for it, so leaving the screen does not stop it.
 */
internal class RunNowLauncher(
    private val scope: CoroutineScope,
    private val context: CoroutineContext,
    private val dispatch: suspend (ScheduledTask) -> String?,
) {
    private val running = AtomicBoolean(false)
    private val current = MutableStateFlow<ScheduledTasksViewModel.RunNowState?>(null)
    val state: StateFlow<ScheduledTasksViewModel.RunNowState?> = current.asStateFlow()

    fun start(task: ScheduledTask) {
        if (!running.compareAndSet(false, true)) return
        current.value = ScheduledTasksViewModel.RunNowState(task.id, ScheduledTasksViewModel.RunStatus.RUNNING)
        scope.launch(context + NonCancellable) {
            var outcome = ScheduledTasksViewModel.RunNowState(task.id, ScheduledTasksViewModel.RunStatus.FAILED)
            try {
                dispatch(task)?.let { session ->
                    outcome = ScheduledTasksViewModel.RunNowState(task.id, ScheduledTasksViewModel.RunStatus.STARTED, session)
                }
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (error: Exception) {
                AppLogger.error(TAG, "Run now failed for task ${task.id}: ${error.javaClass.simpleName}")
            } finally {
                current.value = outcome
                running.set(false)
            }
        }
    }

    fun clear() { current.value = null }
}

/** Cuts [text] to at most [limit] UTF-16 units without leaving half a surrogate pair. */
internal fun clipText(text: String, limit: Int): String {
    if (text.length <= limit) return text
    val end = if (limit > 0 && text[limit - 1].isHighSurrogate()) limit - 1 else limit
    return text.substring(0, end)
}

/** One line of a stored message's text parts. Blank when it has none or the JSON is broken. */
internal fun messagePreview(partsJson: String): String {
    val parts = try {
        JSONArray(partsJson)
    } catch (_: JSONException) {
        return ""
    }
    val text = (0 until parts.length()).mapNotNull { index ->
        parts.optJSONObject(index)?.takeIf { it.opt("type") == "text" }?.opt("value") as? String
    }.joinToString("")
    return clipText(text.trim().replace(Regex("\r\n|\r|\n"), " "), PREVIEW_LIMIT)
}

/** The name a stored model binding points at, or null when it is absent, broken or unknown. */
internal fun bindingName(json: String?, groupName: (String) -> String?, entryName: (String) -> String?): String? {
    val (type, id) = TaskEditorDraft.parsedBinding(json) ?: return null
    return if (type == "group") groupName(id) else entryName(id)
}
