package com.usesenko.app.config.confirm

import com.usesenko.app.config.ConfigRisk
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.UUID

data class PendingConfigChangeItem(
    val id: String = UUID.randomUUID().toString(), val displayName: String, val path: String,
    val oldDisplay: String, val newDisplay: String, val verb: String, val risk: ConfigRisk,
    val isApproved: Boolean = true,
)
data class PendingConfigChange(val id: String = UUID.randomUUID().toString(), val items: List<PendingConfigChangeItem>, val caption: String?)
sealed class ConfirmOutcome {
    data class Approved(val items: List<PendingConfigChangeItem>) : ConfirmOutcome()
    object Rejected : ConfirmOutcome()
    object TimedOut : ConfirmOutcome()
}

/** One user decision at a time, including cleanup when the requesting job is cancelled. */
object ConfigConfirmationGate {
    const val TIMEOUT_MS: Long = 120_000
    var backgroundNotifier: ((PendingConfigChange) -> Boolean)? = null
    var cancelNotification: ((String) -> Unit)? = null
    private val state = MutableStateFlow<PendingConfigChange?>(null)
    val pending: StateFlow<PendingConfigChange?> = state.asStateFlow()
    private val queue = Mutex()
    private val delivery = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val monitor = Any()
    private var answer: CompletableDeferred<ConfirmOutcome>? = null
    private var notified = false

    suspend fun requestConfirmation(change: PendingConfigChange): ConfirmOutcome = queue.withLock {
        val decision = CompletableDeferred<ConfirmOutcome>()
        try {
            withContext(Dispatchers.Main.immediate) {
                synchronized(monitor) { answer = decision; notified = false; state.value = change }
                notifyPending()
            }
            withTimeoutOrNull(TIMEOUT_MS) { decision.await() } ?: ConfirmOutcome.TimedOut
        } finally {
            withContext(NonCancellable + Dispatchers.Main.immediate) {
                synchronized(monitor) { state.value = null; answer = null; notified = false }
                runCatching { cancelNotification?.invoke(change.id) }
            }
        }
    }
    fun userApprove(items: List<PendingConfigChangeItem>) { delivery.launch { synchronized(monitor) { answer?.complete(ConfirmOutcome.Approved(items)) } } }
    fun userReject() { delivery.launch { synchronized(monitor) { answer?.complete(ConfirmOutcome.Rejected) } } }
    fun notifyPending() {
        delivery.launch {
            synchronized(monitor) {
                val change = state.value ?: return@launch
                if (!notified) notified = runCatching { backgroundNotifier?.invoke(change) == true }.getOrDefault(false)
            }
        }
    }
}
