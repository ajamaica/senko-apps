package com.usesenko.app.crash

import android.app.Activity
import android.app.Application
import android.content.Context
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean

object CrashFrequencyDetector {
    @Volatile var pendingShareFiles: List<File>? = null
        private set
    @Volatile private var safeMode = false
    private val listeners = CopyOnWriteArrayList<() -> Unit>()
    private val stateLock = Any()

    /** Calls [listener] when safe mode ends. Returns what removes it again; a listener's owner calls it when it is done. */
    fun registerSafeModeClearedListener(listener: () -> Unit): () -> Unit {
        listeners.add(listener)
        return { listeners.remove(listener) }
    }

    internal fun listenerCount(): Int = listeners.size

    fun isSafeMode(): Boolean = safeMode

    fun shouldForceHomeOnLaunch(context: Context): Boolean =
        preferences(context).getLong("force_home_until", 0) > System.currentTimeMillis()

    fun checkAtLaunch(app: Application) {
        val now = System.currentTimeMillis()
        val preferences = preferences(app)
        if (preferences.getLong("suppress_until", 0) > now) return
        val dismissed = preferences.getLong("dismissed_at", 0)
        val files = CrashReportFiles.crashes(app).filter { it.lastModified() >= now - HOUR && it.lastModified() > dismissed }
        if (files.size < 2) return
        synchronized(stateLock) {
            pendingShareFiles = files
            safeMode = true
        }
        preferences.edit().putLong("force_home_until", now + HOUR).apply()
    }

    fun maybeShowOnActivity(
        activity: Activity,
        onClosed: (() -> Unit)?,
        saveLauncher: (zip: File, onDone: () -> Unit) -> Unit,
    ) {
        if (activity.isFinishing || activity.isDestroyed) {
            onClosed?.invoke()
            return
        }
        val files = synchronized(stateLock) { pendingShareFiles.also { pendingShareFiles = null } }
        if (files.isNullOrEmpty()) {
            onClosed?.invoke()
            return
        }
        preferences(activity).edit().putLong("dismissed_at", System.currentTimeMillis()).apply()
        val completed = AtomicBoolean()
        val finish = {
            if (completed.compareAndSet(false, true)) {
                val notify = synchronized(stateLock) { safeMode.also { safeMode = false } }
                if (notify) listeners.forEach { runCatching { it() } }
                onClosed?.invoke()
            }
        }
        val dismiss = {
            preferences(activity).edit().putLong("suppress_until", System.currentTimeMillis() + 24 * HOUR).apply()
            finish()
        }
        CrashRecoveryDialogs.pick(activity, dismiss) { chosen ->
            if (chosen.isEmpty()) dismiss()
            else CrashRecoveryDialogs.method(activity, chosen.size, dismiss) { method ->
                CrashReportDispatch.send(activity, chosen, method, saveLauncher, finish)
            }
        }
    }

    private fun preferences(context: Context) = context.getSharedPreferences("crash_freq_prefs", Context.MODE_PRIVATE)
    private const val HOUR = 3_600_000L
}
