package com.usesenko.app.offload

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import rikka.shizuku.Shizuku
import rikka.sui.Sui

/** Android and SDK boundary for privileged-service discovery, authorization and execution. */
class ShizukuBackend(private val appContext: Context) {
    companion object {
        const val SHIZUKU_PACKAGE = "moe.shizuku.privileged.api"
        const val AXMANAGER_PACKAGE = "frb.axeron.manager"
        const val SHIZUKU_GITHUB_URL = "https://github.com/RikkaApps/Shizuku/releases"
        const val AXMANAGER_GITHUB_URL = "https://github.com/fahrez182/AxManager/releases"
        const val SUI_GITHUB_URL = "https://github.com/RikkaApps/Sui"
        const val PERMISSION_REQUEST_CODE = 793165
        val SHIZUKU_COMPATIBLE_PACKAGES: List<String> = listOf(SHIZUKU_PACKAGE, AXMANAGER_PACKAGE)

        // Internal and with these parameter names: ShizukuBackendStateTest calls it by name.
        internal fun decideState(binderAlive: Boolean, permissionGranted: Boolean, managerApkInstalled: Boolean): ShizukuManager.State =
            when {
                binderAlive && permissionGranted -> ShizukuManager.State.READY
                binderAlive -> ShizukuManager.State.NEED_PERMISSION
                managerApkInstalled -> ShizukuManager.State.NOT_RUNNING
                else -> ShizukuManager.State.NOT_INSTALLED
            }
    }

    @Volatile private var notifyChange: (() -> Unit)? = null
    private var listening = false
    private val received = Shizuku.OnBinderReceivedListener { notifyChange?.invoke() }
    private val disconnected = Shizuku.OnBinderDeadListener { notifyChange?.invoke() }
    private val permissionResult = Shizuku.OnRequestPermissionResultListener { _, _ -> notifyChange?.invoke() }

    fun isInstalled(): Boolean = installedManagerPackage() != null
    fun isSui(): Boolean = runCatching { Sui.isSui() }.getOrDefault(false)

    @Suppress("DEPRECATION")
    fun installedManagerPackage(): String? = SHIZUKU_COMPATIBLE_PACKAGES.firstOrNull { name ->
        runCatching { appContext.packageManager.getPackageInfo(name, 0) }.isSuccess
    }

    fun isBinderAlive(): Boolean = runCatching { Shizuku.pingBinder() }.getOrDefault(false)
    fun isPermissionGranted(): Boolean = isBinderAlive() &&
        runCatching { Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED }.getOrDefault(false)

    fun snapshot(): ShizukuManager.Snapshot {
        val alive = isBinderAlive()
        val granted = alive && isPermissionGranted()
        val state = decideState(alive, granted, isInstalled())
        return ShizukuManager.Snapshot(
            state,
            version = if (granted) runCatching { if (isBinderAlive()) Shizuku.getVersion() else -1 }.getOrDefault(-1) else -1,
            uid = if (granted) runCatching { if (isBinderAlive()) Shizuku.getUid() else -1 }.getOrDefault(-1) else -1,
            isSui = alive && isSui(),
        )
    }

    @Synchronized
    fun registerListeners(onStateChanged: () -> Unit) {
        notifyChange = onStateChanged
        if (listening) return
        listening = true
        runCatching {
            Shizuku.addBinderReceivedListenerSticky(received)
            Shizuku.addBinderDeadListener(disconnected)
            Shizuku.addRequestPermissionResultListener(permissionResult)
        }
    }

    fun refresh() { notifyChange?.invoke() }

    fun openManagerApp(context: Context) {
        runCatching {
            val launch = installedManagerPackage()?.let { appContext.packageManager.getLaunchIntentForPackage(it) }
            if (launch != null) context.startActivity(launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            else openInstallPage(context, if (isSui()) SUI_GITHUB_URL else SHIZUKU_GITHUB_URL)
        }
    }

    fun openInstallPage(context: Context, url: String) {
        runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
    }

    fun requestPermission() {
        if (!isBinderAlive()) return
        // The binder can disappear between the liveness check and either SDK call.
        runCatching {
            if (!Shizuku.shouldShowRequestPermissionRationale()) Shizuku.requestPermission(PERMISSION_REQUEST_CODE)
        }
    }

    fun runProcess(argv: Array<String>, env: Array<String>?, cwd: String?, timeoutMs: Long): ShizukuManager.ProcessResult {
        if (!isPermissionGranted()) return ShizukuManager.ProcessResult(126, "", "shizuku not ready (state=${snapshot().state})")
        val process = try {
            Shizuku::class.java.getDeclaredMethod("newProcess", Array<String>::class.java, Array<String>::class.java, String::class.java)
                .apply { isAccessible = true }.invoke(null, argv, env, cwd) as Process
        } catch (error: Throwable) {
            return ShizukuManager.ProcessResult(1, "", "shizuku.newProcess unavailable: ${error.message}")
        }
        return PrivilegedProcess.collect(process, timeoutMs)
    }
}
