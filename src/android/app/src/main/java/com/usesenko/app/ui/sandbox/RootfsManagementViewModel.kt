package com.usesenko.app.ui.sandbox

import android.content.Context
import androidx.annotation.StringRes
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.RootfsInstallState
import com.usesenko.app.sandbox.RootfsManager
import com.usesenko.app.sandbox.RustRuntimeKernel
import com.usesenko.app.sandbox.SandboxKernel
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.dropWhile
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.takeWhile
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.CoroutineContext

private const val TAG = "RootfsManagement"

data class RootfsManagementUiState(
    val isInstalled: Boolean = false,
    val isProcessing: Boolean = false,
    val statusMessage: String = "",
    val resultMessage: String? = null,
    val lastOperationSuccess: Boolean = false,
    val rootfsSize: Long = 0L,
    val hasBackup: Boolean = false,
    val installProgress: Float? = null,
    /** False until the page has looked on disk for a backup once. */
    val backupChecked: Boolean = false,
    /** When the backup on offer was finished, in epoch milliseconds; 0 without one. */
    val backupSavedAt: Long = 0L,
)

class RootfsManagementViewModel : ViewModel() {
    private val operations = RootfsOperations(viewModelScope)
    val uiState: StateFlow<RootfsManagementUiState> = operations.state

    fun refresh(context: Context) = operations.refresh(DeviceRootfs(context))
    fun install(context: Context) = operations.install(DeviceRootfs(context))
    fun resetRootfs(context: Context, keepUserData: Boolean) = operations.reset(DeviceRootfs(context), keepUserData)
    fun restoreBackup(context: Context) = operations.restore(DeviceRootfs(context))
}

/** What the operations need from the device, kept apart so they can be tested without one. */
internal interface RootfsHost {
    val installState: Flow<RootfsInstallState>
    fun storeHasRootfs(): Boolean
    suspend fun size(): Long
    suspend fun boot()
    suspend fun reset(keepUserData: Boolean): File?
    suspend fun restore(backup: File)
    /** The one complete home backup on disk, or null. */
    fun backup(): File?
    fun text(@StringRes id: Int, vararg arguments: Any): String
}

/** Holds only the application context, so a running operation never keeps an Activity alive. */
private class DeviceRootfs(context: Context) : RootfsHost {
    private val app = context.applicationContext
    private val manager get() = RootfsManager.getInstance(app)
    private val strings by lazy { LocaleWrap.wrap(app) }

    override val installState: Flow<RootfsInstallState> = flow { emitAll(manager.installState) }
    override fun storeHasRootfs() = File(RustRuntimeKernel.activeDirectory(app), "store/rootfs.bin").exists()
    override suspend fun size() = manager.getRootfsSize()
    override suspend fun boot() = SandboxKernel.boot(app)
    override suspend fun reset(keepUserData: Boolean) = manager.reset(keepUserData)
    override suspend fun restore(backup: File) = manager.restoreUserData(backup)
    override fun backup() = SandboxKernel.homeBackup(app)
    override fun text(id: Int, vararg arguments: Any): String = strings.getString(id, *arguments)
}

/** One visible install step: its status string, the percent that string takes, and the bar. */
internal data class RootfsStep(@StringRes val status: Int, val percent: Int?, val progress: Float)

/** Null for a state that means no install is moving: idle, installed or failed. */
internal fun RootfsInstallState.step(): RootfsStep? = when (this) {
    RootfsInstallState.Preparing -> RootfsStep(R.string.rootfs_status_preparing, null, 0f)
    is RootfsInstallState.Extracting -> {
        val fraction = if (progress.isNaN()) 0f else progress.coerceIn(0f, 1f)
        RootfsStep(R.string.rootfs_status_extracting, (fraction * 100).toInt(), fraction)
    }
    RootfsInstallState.Finalizing -> RootfsStep(R.string.rootfs_status_finalizing, null, 1f)
    RootfsInstallState.Idle, RootfsInstallState.Installed, is RootfsInstallState.Failed -> null
}

/**
 * The steps of the install that starts now. The source is a state flow that still holds
 * the last run's outcome, so anything terminal before the first real step is old news.
 */
internal fun Flow<RootfsInstallState>.operationSteps(): Flow<RootfsStep> =
    map { it.step() }.dropWhile { it == null }.takeWhile { it != null }.filterNotNull()

/**
 * Install, reset and restore. Calls come from the main thread and each claims the
 * processing flag before it returns, so a second call is refused at once. Confirmed work
 * runs to the end even if the screen goes away. Everything here stays on [scope]'s
 * dispatcher except the [io] sections.
 */
internal class RootfsOperations(
    private val scope: CoroutineScope,
    private val io: CoroutineContext = Dispatchers.IO,
) {
    private val ui = MutableStateFlow(RootfsManagementUiState())
    val state: StateFlow<RootfsManagementUiState> = ui.asStateFlow()

    private var refreshing: Job? = null

    fun refresh(host: RootfsHost) {
        refreshing?.cancel()
        refreshing = scope.launch {
            val installed = withContext(io) { readInstalled(host) }
            ui.update { it.copy(isInstalled = installed, rootfsSize = if (installed) it.rootfsSize else 0L) }
            lookForBackup(host)
            if (installed) readSize(host)?.let { size -> ui.update { it.copy(rootfsSize = size) } }
        }
    }

    fun install(host: RootfsHost) {
        if (!claim(host.text(R.string.rootfs_status_installing), progress = 0f)) return
        operate(host, R.string.rootfs_result_install_failed) {
            val mirror = launch {
                host.installState.operationSteps().flowOn(io).collect { step ->
                    val status = if (step.percent != null) host.text(step.status, step.percent) else host.text(step.status)
                    ui.update { it.copy(statusMessage = status, installProgress = step.progress) }
                }
            }
            try {
                withContext(io) { host.boot() }
            } finally {
                mirror.cancelAndJoin()
            }
            settle(host.text(R.string.rootfs_result_installed), success = true)
            refresh(host)
        }
    }

    fun reset(host: RootfsHost, keepUserData: Boolean) {
        val status = if (keepUserData) R.string.rootfs_status_backing_up_resetting else R.string.rootfs_status_resetting
        if (!claim(host.text(status))) return
        operate(host, R.string.rootfs_result_reset_failed) {
            val saved = withContext(io) { host.reset(keepUserData) }
            lookForBackup(host)
            val message = if (saved != null) R.string.rootfs_result_reset_with_backup else R.string.rootfs_result_reset_complete
            settle(host.text(message), success = true)
            refresh(host)
        }
    }

    fun restore(host: RootfsHost) {
        if (!claim(host.text(R.string.rootfs_status_restoring))) return
        operate(host, R.string.rootfs_result_restore_failed) {
            val saved = lookForBackup(host)
            if (saved == null) {
                settle(host.text(R.string.rootfs_result_no_backup), success = false)
                return@operate
            }
            withContext(io) { host.restore(saved) }
            // The backup stays on disk after a restore, so the row stays too.
            lookForBackup(host)
            settle(host.text(R.string.rootfs_result_restored), success = true)
            refresh(host)
        }
    }

    /**
     * Whether a backup can be restored is read from disk every time, never remembered: the page
     * may be new, or the app restarted, since the reset that made it.
     */
    private suspend fun lookForBackup(host: RootfsHost): File? {
        val found = try {
            withContext(io) { host.backup() }
        } catch (cancel: CancellationException) {
            throw cancel
        } catch (error: Exception) {
            AppLogger.warning(TAG, "Could not look for a backup: ${error.javaClass.simpleName}")
            null
        }
        // A backup's folder was last changed when its reset finished it.
        val savedAt = if (found == null) 0L else withContext(io) { found.lastModified() }
        ui.update { it.copy(hasBackup = found != null, backupChecked = true, backupSavedAt = savedAt) }
        return found
    }

    private fun claim(status: String, progress: Float? = null): Boolean {
        var claimed = false
        ui.update { current ->
            claimed = !current.isProcessing
            if (!claimed) current
            else current.copy(isProcessing = true, statusMessage = status, resultMessage = null, installProgress = progress)
        }
        return claimed
    }

    private fun operate(host: RootfsHost, @StringRes failure: Int, work: suspend CoroutineScope.() -> Unit) {
        scope.launch {
            withContext(NonCancellable) {
                try {
                    work()
                } catch (cancel: CancellationException) {
                    ui.update { it.copy(isProcessing = false, installProgress = null) }
                    throw cancel
                } catch (error: Exception) {
                    settle(host.text(failure, error.message ?: error.javaClass.simpleName), success = false)
                }
            }
        }
    }

    private fun settle(message: String, success: Boolean) {
        ui.update {
            it.copy(isProcessing = false, installProgress = null, resultMessage = message, lastOperationSuccess = success)
        }
    }

    // An unreadable generation pointer reads as not installed, so the screen can still offer a reset.
    private fun readInstalled(host: RootfsHost): Boolean = try {
        host.storeHasRootfs()
    } catch (cancel: CancellationException) {
        throw cancel
    } catch (error: Exception) {
        AppLogger.warning(TAG, "Could not read the active runtime: ${error.javaClass.simpleName}")
        false
    }

    private suspend fun readSize(host: RootfsHost): Long? = try {
        withContext(io) { host.size() }
    } catch (cancel: CancellationException) {
        throw cancel
    } catch (error: Exception) {
        AppLogger.warning(TAG, "Could not measure the runtime: ${error.javaClass.simpleName}")
        null
    }
}
