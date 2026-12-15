package com.usesenko.app.publish

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * The Published apps list: every app of the owner, and pause, resume and delete on each. It
 * calls the same [PublishFlow] as the agent's command, so delete shows the same sheet and drops
 * the same folder records. No Android here; the screen and the view model sit on top.
 */
internal class PublishedAppsModel(private val environment: PublishEnvironment) {
    enum class Status { LIVE, PAUSED, PLAN_ENDED, TAKEN_DOWN }

    data class App(val id: String, val name: String, val url: String?, val status: Status) {
        /** A taken-down app can only be looked at: its owner cannot change it. */
        val canChange: Boolean get() = status != Status.TAKEN_DOWN
    }

    sealed interface State {
        data object Loading : State
        /** Publishing is off, the backend cannot be reached, or it answered something unexpected. */
        data class Unavailable(val message: String) : State
        data object NoSubscription : State
        /** [canPublish] false with apps: the plan ended, and what was published is still listed. */
        data class Loaded(val apps: List<App>, val limit: Int, val canPublish: Boolean) : State
    }

    private val current = MutableStateFlow<State>(State.Loading)
    val state: StateFlow<State> = current
    private val working = MutableStateFlow<Set<String>>(emptySet())
    /** The apps an action is running on; their buttons are off meanwhile. */
    val busy: StateFlow<Set<String>> = working
    private val errors = MutableStateFlow<Map<String, String>>(emptyMap())
    /** Why the last action on an app failed, in the backend's words. */
    val rowError: StateFlow<Map<String, String>> = errors

    suspend fun load() {
        try {
            val account = environment.backend.list()
            val apps = account.apps.map { app(it) }
            current.value = if (!account.canPublish && apps.isEmpty()) State.NoSubscription
                else State.Loaded(apps, account.limit, account.canPublish)
            // A message about an app that is gone has nothing left to sit on.
            errors.update { shown -> shown.filterKeys { id -> apps.any { it.id == id } } }
        } catch (e: PublishException) {
            current.value = State.Unavailable(e.message.orEmpty())
        }
    }

    suspend fun pause(id: String) = act(id) { replace(app(PublishFlow.pause(environment) { id })) }
    suspend fun resume(id: String) = act(id) { replace(app(PublishFlow.resume(environment) { id })) }

    /** Asks through the delete sheet first; Cancel leaves the row as it was and says nothing. */
    suspend fun delete(id: String) = act(id) {
        PublishFlow.delete(id, environment)
        current.update { shown -> if (shown is State.Loaded) shown.copy(apps = shown.apps.filterNot { it.id == id }) else shown }
    }

    /**
     * One action per app at a time. On failure the row is untouched, so it shows what it showed
     * before, with the reason under it.
     */
    private suspend fun act(id: String, action: suspend () -> Unit) {
        var mine = false
        working.update { running -> if (id in running) running else (running + id).also { mine = true } }
        if (!mine) return
        errors.update { it - id }
        try {
            action()
        } catch (e: PublishException) {
            if (e.exit != PublishException.EXIT_CANCELLED) errors.update { it + (id to e.message.orEmpty()) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            errors.update { it + (id to PublishException.failed().message.orEmpty()) }
        } finally {
            working.update { it - id }
        }
    }

    private fun replace(changed: App) {
        current.update { shown -> if (shown is State.Loaded) shown.copy(apps = shown.apps.map { if (it.id == changed.id) changed else it }) else shown }
    }

    companion object {
        /** One app of the backend's list, as the screens show it. */
        fun app(json: JSONObject) = App(
            id = json.optString("id"),
            name = PublishPacker.cleanName(json.optString("name")) ?: "App",
            url = PublishFlow.url(json),
            status = when {
                json.optString("status") == "blocked" -> Status.TAKEN_DOWN
                json.optString("status") == "paused" && json.optString("paused_reason") == "plan" -> Status.PLAN_ENDED
                json.optString("status") == "paused" -> Status.PAUSED
                else -> Status.LIVE
            },
        )
    }
}

class PublishedAppsViewModel(application: Application) : AndroidViewModel(application) {
    // No chat: the list belongs to the account, and the person's tap is them being there.
    internal val model = PublishedAppsModel(PublishUi.environment(application, session = null))
    private val reloading = MutableStateFlow(false)
    val refreshing: StateFlow<Boolean> = reloading

    init { refresh() }

    fun refresh() {
        if (reloading.value) return
        reloading.value = true
        viewModelScope.launch { try { model.load() } finally { reloading.value = false } }
    }

    fun pause(id: String) { viewModelScope.launch { model.pause(id) } }
    fun resume(id: String) { viewModelScope.launch { model.resume(id) } }
    fun delete(id: String) { viewModelScope.launch { model.delete(id) } }
}
