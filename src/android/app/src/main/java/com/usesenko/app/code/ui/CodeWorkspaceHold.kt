package com.usesenko.app.code.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import com.usesenko.app.code.core.CodeCoordinator
import com.usesenko.app.code.core.CodeProjectId
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Where a workspace's hold on its project stands. */
sealed interface CodeHoldState {
    data object Idle : CodeHoldState
    data object Opening : CodeHoldState
    data object Open : CodeHoldState
    data class Failed(val error: Throwable) : CodeHoldState
    data object Released : CodeHoldState
}

/**
 * Takes the coordinator's hold on one project and gives it back exactly once. [start] opens at most once per owner;
 * the open runs on [scope], which nobody cancels mid-open, so a hold that is taken is always recorded. [clear] releases
 * it, also when it arrives while the open is still running (the hold is released as soon as the open returns). Plain
 * JVM code; [CodeWorkspaceHold] keeps one per workspace for as long as its ViewModel lives (configuration changes, not
 * process death: a new process starts with no hold and opens again).
 */
class CodeHoldOwner(
    private val scope: CoroutineScope,
    private val open: suspend (CodeProjectId) -> Unit,
    private val close: suspend (CodeProjectId) -> Unit,
) {
    private val lock = Mutex()
    private var started = false
    private var cleared = false
    private var held: CodeProjectId? = null
    private val mutableState = MutableStateFlow<CodeHoldState>(CodeHoldState.Idle)
    val state: StateFlow<CodeHoldState> = mutableState

    /** Opens [id] once; later calls (a recreated activity) do nothing. */
    fun start(id: CodeProjectId) {
        if (started) return
        started = true
        mutableState.value = CodeHoldState.Opening
        scope.launch {
            val result = runCatching { open(id) }
            val releaseNow = lock.withLock {
                when {
                    result.isFailure -> false
                    cleared -> true
                    else -> { held = id; false }
                }
            }
            if (releaseNow) runCatching { close(id) }
            mutableState.value = result.fold(
                onSuccess = { if (releaseNow) CodeHoldState.Released else CodeHoldState.Open },
                onFailure = { CodeHoldState.Failed(it) },
            )
        }
    }

    /** Gives the hold back (now, or when a running open returns). */
    fun clear() {
        scope.launch {
            val id = lock.withLock {
                cleared = true
                held.also { held = null }
            } ?: return@launch
            runCatching { close(id) }
            mutableState.value = CodeHoldState.Released
        }
    }
}

/**
 * The workspace's [CodeWorkspaceModel] and the [CodeHoldOwner] that loads it (taking the project's hold) and closes it
 * (closing its buffers, then giving the hold back), kept across configuration changes and cleared when the workspace
 * goes away.
 */
class CodeWorkspaceHold(application: Application) : AndroidViewModel(application) {
    private val coordinator = CodeCoordinator.shared(application)

    /** Not viewModelScope: that is cancelled in onCleared, and the close (a save, then the release) must still run. */
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var model: CodeWorkspaceModel? = null

    /** Debug builds only: the `codeAskFake` extra, read when the workspace is made. */
    var fakeAsk: String? = null

    /** The workspace for [id], made once, with the project's Senko chat. */
    fun workspace(id: CodeProjectId): CodeWorkspaceModel = model ?: CodeWorkspaceModel(id, coordinator, scope,
        senkoChats = com.usesenko.app.code.senko.CodeAskLaunch.chats(getApplication(), fakeAsk), appContext = getApplication()).also { model = it }

    val owner = CodeHoldOwner(scope, open = { workspace(it).load() }, close = { model?.close() })

    /**
     * Another project's chat row: the workspace closes as a close nobody answered (unsaved edits kept: see
     * [CodeWorkspaceModel.close]) on the hold's scope, then the newest target opens, once ([CodeProjectSwitch]).
     */
    val projectSwitch = CodeProjectSwitch<android.content.Intent>(scope, close = { model?.close() })

    override fun onCleared() {
        owner.clear()
    }
}
