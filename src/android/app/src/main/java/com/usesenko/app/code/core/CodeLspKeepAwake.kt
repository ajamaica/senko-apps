package com.usesenko.app.code.core

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper

/**
 * Keeps the process running while a project's language servers are watched and stopped for the background
 * (CodeLanguageService's background rule). Since Android 14 the cached-apps freezer can freeze a backgrounded app within
 * seconds, as iOS suspends one: a coroutine timer then never fires and the SE_LSP_STOP that tells the machine to stop never
 * leaves. While any hold is out, a job ([Job]: expedited on Android 12 and later, immediate before) is asked for.
 *
 * Only a job that is RUNNING keeps the process from being cached and frozen; one that is merely scheduled does not. The
 * system may accept the job and start it late (no expedited quota left: it runs later as a regular job; a restricted
 * standby bucket defers it), so a hold is [CodeBackgroundHold.confirmed] only once [Job.onStartJob] has run. The service
 * treats a hold not confirmed within its bound (2 s, well inside the freezer's delay) as denied and stops the servers at
 * once while the process still runs; a job the system refuses to schedule is denied at once. The job does nothing
 * itself; it ends when the last hold ends. If the system stops it first ([Job.onStopJob]), each hold's `expired` runs on
 * the main thread. No notification, nothing shown, nothing logged. iOS twin: the `beginBackgroundTask` hold in
 * CodeLanguageService.swift.
 */
object CodeLspKeepAwake {
    private const val JOB_ID = 0x5C0DE15
    private val main by lazy { Handler(Looper.getMainLooper()) }

    private class Token(val expired: () -> Unit) {
        @Volatile var started = false
    }

    private val lock = Any()
    private val tokens = LinkedHashSet<Token>()
    private var running: Pair<JobService, JobParameters>? = null

    /** The app's holder (main thread). [schedule] asks the system for the job (tests give one that never starts it). */
    fun holder(context: Context, schedule: (Context) -> Boolean = ::schedule): CodeBackgroundHolder {
        val app = context.applicationContext
        return CodeBackgroundHolder { expired -> begin(app, expired, schedule) }
    }

    private fun begin(context: Context, expired: () -> Unit, schedule: (Context) -> Boolean): CodeBackgroundHold {
        val token = Token(expired)
        val needsJob = synchronized(lock) {
            tokens.add(token)
            // A job already running holds this one too.
            if (running != null) token.started = true
            running == null
        }
        if (needsJob && !schedule(context)) {
            synchronized(lock) { tokens.remove(token) }
            return CodeBackgroundHold(denied = true, remaining = { null }, end = {})
        }
        var ended = false
        return CodeBackgroundHold(denied = false, remaining = { null }, end = {
            if (!ended) {
                ended = true
                end(context, token)
            }
        }, confirmed = { token.started })
    }

    fun schedule(context: Context): Boolean = runCatching {
        val scheduler = context.getSystemService(JobScheduler::class.java) ?: return false
        val info = JobInfo.Builder(JOB_ID, ComponentName(context, Job::class.java)).apply {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) setExpedited(true) else setOverrideDeadline(0)
        }.build()
        scheduler.schedule(info) == JobScheduler.RESULT_SUCCESS
    }.getOrDefault(false)

    private fun end(context: Context, token: Token) {
        // One critical section: a hold that begins meanwhile either sees the job still running or schedules its own.
        val (finish, cancel) = synchronized(lock) {
            tokens.remove(token)
            if (tokens.isNotEmpty()) null to false
            else { val job = running; running = null; job to (job == null) }
        }
        if (finish != null) finish.first.jobFinished(finish.second, false)
        else if (cancel) runCatching { context.getSystemService(JobScheduler::class.java)?.cancel(JOB_ID) }
    }

    /** Tests: whether the job is running now. */
    internal val isRunning: Boolean get() = synchronized(lock) { running != null }

    /** The job: it runs while holds are out. */
    class Job : JobService() {
        override fun onStartJob(params: JobParameters): Boolean = synchronized(lock) {
            if (tokens.isEmpty()) return@synchronized false
            running = this to params
            tokens.forEach { it.started = true }
            true
        }

        override fun onStopJob(params: JobParameters): Boolean {
            val expired = synchronized(lock) {
                running = null
                tokens.toList().also { tokens.clear() }
            }
            // The holds' owners stop their servers with what time is left and give the time back.
            main.post { expired.forEach { runCatching { it.expired() } } }
            return false
        }
    }
}
