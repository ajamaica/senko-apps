package com.usesenko.app.data.repository

import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderInstance
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import java.util.Calendar
import java.util.TimeZone

/** Run at most one automatic refresh batch at a time, in the caller's scope. */
internal class ProviderRefreshSchedule(
    private val lastRun: () -> Long,
    private val recordRun: (Long) -> Unit,
    private val loaded: suspend () -> Unit,
    private val snapshot: () -> ProviderConfig,
    private val refresh: suspend (ProviderInstance) -> Unit,
    private val clock: () -> Long = System::currentTimeMillis,
    private val info: (String) -> Unit = {},
    private val failure: (ProviderInstance, Exception) -> Unit = { _, _ -> },
) {
    private val lock = Any()
    private var active = false

    fun schedule(scope: CoroutineScope) {
        val started = synchronized(lock) {
            val last = lastRun()
            val now = clock()
            if (last > 0 && sameDay(last, now)) {
                info("[ModelList] refreshAllModelsIfNeeded SKIP — already refreshed today")
                return
            }
            if (active) return
            active = true
            now
        }
        val job = try {
            scope.launch {
                loaded()
                val enabled = snapshot().instances.filter { it.isEnabled }
                if (enabled.isEmpty()) {
                    info("[ModelList] refreshAllModelsIfNeeded SKIP — no enabled instances")
                    return@launch
                }
                info("[ModelList] refreshAllModelsIfNeeded FIRE — ${enabled.size} instances")
                recordRun(started)
                for (instance in enabled) launch {
                    if (snapshot().modelEntries.any { it.providerInstanceId == instance.id && it.isCustom }) {
                        info("[ModelList] autoRefresh SKIP ${instance.label} — has custom models")
                    } else {
                        try {
                            refresh(instance)
                        } catch (cancelled: CancellationException) {
                            throw cancelled
                        } catch (error: Exception) {
                            failure(instance, error)
                        }
                    }
                }
            }
        } catch (error: Throwable) {
            release()
            throw error
        }
        // Also runs when an already-cancelled scope never enters the launch body.
        job.invokeOnCompletion { release() }
    }

    private fun release() = synchronized(lock) { active = false }

    companion object {
        internal fun sameDay(first: Long, second: Long, zone: TimeZone = TimeZone.getDefault()): Boolean {
            fun day(time: Long): Pair<Int, Int> = Calendar.getInstance(zone).run {
                timeInMillis = time
                get(Calendar.YEAR) to get(Calendar.DAY_OF_YEAR)
            }
            return day(first) == day(second)
        }
    }
}
