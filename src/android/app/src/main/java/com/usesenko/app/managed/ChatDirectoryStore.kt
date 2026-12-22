package com.usesenko.app.managed

import com.usesenko.app.managed.SenkoApiClient.ChatConnection
import com.usesenko.app.managed.SenkoApiClient.ChatDirectory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * The signed-in account's apps and what is happening to them, matching iOS `ChatDirectoryStore`. [Page] is the sign-in
 * page to open.
 */
class ChatDirectoryStore<Page : Any>(
    private val load: suspend () -> ChatDirectory,
    private val change: suspend (id: String, connect: Boolean) -> Page?,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
) {
    /**
     * [directory] is null until the first answer arrives. [working] is the app whose button was tapped, until the
     * request finishes. [epoch] changes when an older answer must no longer be shown.
     */
    data class State(
        val directory: ChatDirectory? = null, val refreshing: Boolean = false, val working: String? = null,
        val failed: Boolean = false, val epoch: Int = 0,
    )

    private val mutable = MutableStateFlow(State())
    val state: StateFlow<State> = mutable.asStateFlow()

    /** The account changed or ended. */
    fun reset() = mutable.update { State(epoch = it.epoch + 1) }

    fun reportFailure() = mutable.update { it.copy(failed = true) }

    /** Applies [next] only while the request that started at [epoch] is still the current one. */
    private fun finish(epoch: Int, next: (State) -> State) = mutable.update { if (it.epoch == epoch) next(it) else it }

    /** Finishes even if the screen closes, so the next visit has the list. */
    fun refresh() {
        val before = state.value
        if (before.refreshing || before.working != null) return
        if (!mutable.compareAndSet(before, before.copy(refreshing = true, failed = false))) return
        scope.launch {
            try {
                val answer = load()
                finish(before.epoch) { it.copy(directory = answer, refreshing = false) }
            } catch (error: CancellationException) {
                finish(before.epoch) { it.copy(refreshing = false) }
                throw error
            } catch (_: Exception) {
                finish(before.epoch) { it.copy(refreshing = false, failed = true) }
            }
        }
    }

    /** Starts a sign-in and returns its page, or removes a connection and returns null. */
    suspend fun update(service: ChatConnection): Page? {
        val before = state.value
        if (before.working != null) return null
        val epoch = before.epoch + 1
        val started = before.copy(refreshing = false, working = service.id, failed = false, epoch = epoch)
        if (!mutable.compareAndSet(before, started)) return null
        try {
            val page = try {
                change(service.id, service.status == "available")
            } catch (error: SenkoApiException) {
                if (error.status != 402) throw error
                // A connection on another device may have used the last slot.
                null
            }
            if (state.value.epoch != epoch) return null
            if (page == null) {
                val answer = load()
                finish(epoch) { it.copy(directory = answer) }
            } else {
                finish(epoch) { it.copy(directory = it.directory?.pending(service.id)) }
            }
            return page
        } catch (error: CancellationException) {
            throw error
        } catch (_: Exception) {
            finish(epoch) { it.copy(failed = true) }
            return null
        } finally {
            finish(epoch) { it.copy(working = null) }
        }
    }

    private fun ChatDirectory.pending(id: String) = copy(
        services = services.map { if (it.id == id) it.copy(status = "pending") else it }, used = used?.plus(1),
    )
}
