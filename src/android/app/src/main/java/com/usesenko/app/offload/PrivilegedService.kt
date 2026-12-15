package com.usesenko.app.offload

import android.app.Application
import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Application-wide publication of the privileged service's current capabilities. */
object ShizukuManager {
    enum class State { NOT_INSTALLED, NOT_RUNNING, NEED_PERMISSION, READY }

    data class Snapshot(
        val state: State,
        val version: Int = -1,
        val uid: Int = -1,
        val isSui: Boolean = false,
    )

    data class ProcessResult(val exitCode: Int, val stdout: String, val stderr: String) {
        val combined: String get() = if (stderr.isEmpty()) stdout else "$stdout\n$stderr".trimEnd()
    }

    private val published = MutableStateFlow(Snapshot(State.NOT_INSTALLED))
    val snapshot: StateFlow<Snapshot> = published.asStateFlow()
    @Volatile private var service: ShizukuBackend? = null

    @Synchronized
    fun init(app: Application) {
        if (service != null) return
        val created = ShizukuBackend(app.applicationContext)
        created.registerListeners { refresh() }
        service = created
        refresh()
    }

    @Synchronized
    fun refresh() {
        service?.let { published.value = it.snapshot() }
    }

    fun isReady(): Boolean = published.value.state == State.READY
    fun isInstalled(): Boolean = service?.isInstalled() ?: false
    fun isSui(): Boolean = published.value.isSui
    fun installedManagerPackage(): String? = service?.installedManagerPackage()

    fun requestPermission(): Boolean {
        val current = service ?: return false
        if (!current.isBinderAlive()) return false
        current.requestPermission()
        return true
    }

    fun openShizukuApp(context: Context) { service?.openManagerApp(context) }
    fun openInstallPage(context: Context) { service?.openInstallPage(context, ShizukuBackend.SHIZUKU_GITHUB_URL) }
    fun openInstallPage(context: Context, url: String) { service?.openInstallPage(context, url) }

    fun runProcess(
        argv: Array<String>,
        env: Array<String>? = null,
        cwd: String? = null,
        timeoutMs: Long = 5000,
    ): ProcessResult = service?.runProcess(argv, env, cwd, timeoutMs)
        ?: ProcessResult(126, "", "shizuku not ready (state=${published.value.state})")
}
