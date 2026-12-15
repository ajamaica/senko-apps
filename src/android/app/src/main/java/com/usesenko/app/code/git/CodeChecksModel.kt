package com.usesenko.app.code.git

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/** Where [CodeChecksModel] reads check runs: [GitHubClient], or a test's. */
fun interface GitHubChecksSource {
    suspend fun checkRuns(owner: String, repo: String, ref: String, etag: String?): GitHubCheckRuns?
}

/** The model's time (epoch milliseconds): the system clock, or a test's. */
interface CodeChecksClock {
    fun now(): Long
    suspend fun sleepUntil(millis: Long)
}

object SystemChecksClock : CodeChecksClock {
    override fun now() = System.currentTimeMillis()
    override suspend fun sleepUntil(millis: Long) = delay(maxOf(0L, millis - now()))
}

/** The checks of one pushed ref at a glance. */
sealed interface ChecksSummary {
    /** None yet, or one still running. */
    data object Pending : ChecksSummary
    data object Passed : ChecksSummary
    /** Every run finished and [count] failed. */
    data class Failed(val count: Int) : ChecksSummary
}

/**
 * The live checks of a pushed ref, for the checks card: polls GitHub every [POLL_MILLIS] with the last ETag (a 304 costs
 * no rate limit), stops once every run has finished (or after [NO_RUNS_LIMIT_MILLIS] with none), waits out a rate limit
 * until its reset, and stops for good when signed out or the repository can't be read. Polling runs in [scope] while
 * the card shows it ([start] / [stop]). iOS twin: Code/Git/CodeChecksModel.swift.
 */
class CodeChecksModel(
    private val source: GitHubChecksSource,
    private val clock: CodeChecksClock = SystemChecksClock,
    private val scope: CoroutineScope,
) {
    private val runsState = MutableStateFlow<List<GitHubCheckRun>>(emptyList())
    private val summaryState = MutableStateFlow<ChecksSummary>(ChecksSummary.Pending)
    private val failureState = MutableStateFlow<GitHubFailure?>(null)
    private val pollingState = MutableStateFlow(false)

    val runs: StateFlow<List<GitHubCheckRun>> = runsState.asStateFlow()
    val summary: StateFlow<ChecksSummary> = summaryState.asStateFlow()
    /** Why polling stopped early (null while it runs or after it ended normally). */
    val failure: StateFlow<GitHubFailure?> = failureState.asStateFlow()
    val isPolling: StateFlow<Boolean> = pollingState.asStateFlow()

    internal var job: Job? = null
        private set

    fun start(owner: String, repo: String, ref: String) {
        stop()
        runsState.value = emptyList()
        summaryState.value = ChecksSummary.Pending
        failureState.value = null
        pollingState.value = true
        job = scope.launch {
            try {
                poll(owner, repo, ref)
            } finally {
                // A newer start owns the flag once it replaced this job.
                if (job == null || job === coroutineContext[Job]) pollingState.value = false
            }
        }
    }

    fun stop() {
        job?.cancel()
        job = null
        pollingState.value = false
    }

    private suspend fun poll(owner: String, repo: String, ref: String) {
        val started = clock.now()
        var etag: String? = null
        var errors = 0
        while (currentCoroutineContext().isActive) {
            val wake: Long = try {
                source.checkRuns(owner, repo, ref, etag)?.let { answer ->
                    runsState.value = answer.runs
                    etag = answer.etag ?: etag
                }
                errors = 0
                val runs = runsState.value
                summaryState.value = summary(runs)
                if (runs.isNotEmpty() && runs.all { it.isCompleted }) return
                if (runs.isEmpty() && clock.now() - started >= NO_RUNS_LIMIT_MILLIS) return
                clock.now() + POLL_MILLIS
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: GitHubFailure) {
                when {
                    failure is GitHubFailure.RateLimited -> maxOf(failure.resetMillis, clock.now() + 1000)
                    failure is GitHubFailure.Network || failure is GitHubFailure.BadResponse ||
                        (failure is GitHubFailure.Http && failure.status in 500..599) -> {
                        errors += 1
                        if (errors >= MAX_ERRORS) { failureState.value = failure; return }
                        clock.now() + ERROR_BACKOFF_MILLIS
                    }
                    else -> { failureState.value = failure; return }
                }
            }
            clock.sleepUntil(wake)
        }
    }

    companion object {
        const val POLL_MILLIS = 15_000L
        /** After a failure that may pass (no connection, a 5xx), the next try; [MAX_ERRORS] in a row stop the model. */
        const val ERROR_BACKOFF_MILLIS = 60_000L
        const val MAX_ERRORS = 5
        /** With no runs at all after this long, the ref has no checks. */
        const val NO_RUNS_LIMIT_MILLIS = 600_000L

        /** Pending while there are no runs or one hasn't finished; then passed, or failed with the number of failures. */
        fun summary(runs: List<GitHubCheckRun>): ChecksSummary {
            if (runs.isEmpty() || !runs.all { it.isCompleted }) return ChecksSummary.Pending
            val failed = runs.count { it.isFailure }
            return if (failed == 0) ChecksSummary.Passed else ChecksSummary.Failed(failed)
        }
    }
}
