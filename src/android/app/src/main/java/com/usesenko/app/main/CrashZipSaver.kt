package com.usesenko.app.main

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import java.io.File
import java.io.IOException
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private const val TAG = "CrashZipSaver"
private const val ZIP_MIME = "application/zip"
private const val RESTART_TOAST_MS = 1_200L

/**
 * Tracks each crash zip save from opening the picker until done has run. It belongs to the
 * process, not an Activity: a theme or font change can recreate the Activity under the picker or
 * during the copy, and the replacement must finish that save, not end the process around it.
 * Call it from the main thread.
 */
internal class CrashSaves(private val scope: CoroutineScope, private val io: CoroutineContext) {
    private class Pick(val zip: File, val onDone: () -> Unit)

    private var pick: Pick? = null
    private var unsettled = 0
    private val idleActions = ArrayDeque<() -> Unit>()

    /** A pick still open is abandoned last, so its done cannot find the saves idle. */
    fun begin(zip: File, onDone: () -> Unit) {
        val earlier = pick
        pick = Pick(zip, onDone)
        unsettled++
        earlier?.let(::settle)
    }

    /** The picker was cancelled or never opened. */
    fun abandon() {
        pick?.let {
            pick = null
            settle(it)
        }
    }

    /** Writes the picked document, then runs [afterWrite] on success. Done runs once either way. */
    fun finish(write: suspend (File) -> Unit, afterWrite: () -> Unit) {
        val finished = pick ?: return
        pick = null
        scope.launch {
            try {
                withContext(io) { write(finished.zip) }
                afterWrite()
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                AppLogger.warning(TAG, "cannot write the crash zip: ${error.javaClass.simpleName}")
            } finally {
                settle(finished)
            }
        }
    }

    /** Runs [action] once no save is open, immediately if none is. */
    fun whenIdle(action: () -> Unit) {
        if (unsettled == 0) action() else idleActions.addLast(action)
    }

    private fun settle(finished: Pick) {
        try {
            finished.onDone()
        } finally {
            unsettled--
            if (unsettled == 0) while (idleActions.isNotEmpty()) idleActions.removeFirst().invoke()
        }
    }

    companion object {
        val shared by lazy {
            CrashSaves(CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate), Dispatchers.IO)
        }
    }
}

/**
 * Lets the user pick where a crash report zip goes. Construct it before the Activity starts,
 * since it registers a result launcher.
 */
internal class CrashZipSaver(private val activity: ComponentActivity) {
    private val picker = activity.registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
        ::onPicked,
    )

    fun save(zip: File, onDone: () -> Unit) {
        CrashSaves.shared.begin(zip, onDone)
        val request = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(ZIP_MIME)
            .putExtra(Intent.EXTRA_TITLE, zip.name)
        try {
            picker.launch(request)
        } catch (error: Exception) {
            AppLogger.warning(TAG, "cannot open the save picker: ${error.javaClass.simpleName}")
            CrashSaves.shared.abandon()
        }
    }

    private fun onPicked(result: ActivityResult) {
        // The running save can outlive this Activity, so it holds only the application.
        val app = activity.applicationContext
        val target = result.data?.data?.takeIf { result.resultCode == Activity.RESULT_OK }
        if (target == null) {
            CrashSaves.shared.abandon()
        } else {
            CrashSaves.shared.finish(write = { copy(app, it, target) }, afterWrite = { openSaved(app, target) })
        }
    }
}

private fun copy(app: Context, zip: File, target: Uri) {
    val sink = app.contentResolver.openOutputStream(target)
        ?: throw IOException("no output stream for the chosen document")
    sink.use { output -> zip.inputStream().use { input -> input.copyTo(output) } }
}

/**
 * Shows the saved zip in another app. Senko's own share receiver also accepts zips, and taking the
 * logs back in would open a chat with them attached on the next launch, so it is never offered.
 */
private fun openSaved(app: Context, target: Uri) {
    val view = Intent(Intent.ACTION_VIEW)
        .setDataAndType(target, ZIP_MIME)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
    try {
        val viewers = app.packageManager.queryIntentActivities(view, 0)
            .map { it.activityInfo }
            .filter { it.packageName != app.packageName }
        val launch = when (viewers.size) {
            0 -> {
                AppLogger.info(TAG, "no other app opens zips; the saved file is left in place")
                return
            }
            1 -> view.setClassName(viewers[0].packageName, viewers[0].name)
            else -> Intent.createChooser(view, null)
                .putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, ownViewers(app, view))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        app.startActivity(launch)
    } catch (error: Exception) {
        AppLogger.warning(TAG, "nothing opened the saved zip: ${error.javaClass.simpleName}")
    }
}

private fun ownViewers(app: Context, view: Intent): Array<android.content.ComponentName> =
    app.packageManager.queryIntentActivities(Intent(view).setPackage(app.packageName), 0)
        .map { android.content.ComponentName(it.activityInfo.packageName, it.activityInfo.name) }
        .toTypedArray()

private var restartScheduled = false

/**
 * A half-built Application never recovers within its process, so the user is told to reopen
 * Senko and the process ends. Relaunching an Activity here races OEM task restore and can leave
 * two tasks; finishing alone would land on this same dialog at every tap.
 *
 * An open save goes first, so a killed process cannot leave a partial document. Both the Activity
 * that started the save and its replacement arrive here; only the first schedules the end. The
 * live one must stay until then, because a pending picker result needs it.
 */
internal fun endHalfBuiltProcess(activity: Activity) {
    CrashSaves.shared.whenIdle {
        if (!restartScheduled) {
            restartScheduled = true
            try {
                val message = activity.getString(R.string.crash_safe_mode_restart_needed)
                // style: exception (System alerts, menus and lists: a toast with no screen; crash recovery: the process ends right after it)
                Toast.makeText(activity.applicationContext, message, Toast.LENGTH_LONG).show()
            } catch (error: Exception) {
                AppLogger.warning(TAG, "cannot show the restart message: ${error.javaClass.simpleName}")
            }
            Handler(Looper.getMainLooper()).postDelayed({ Process.killProcess(Process.myPid()) }, RESTART_TOAST_MS)
        }
        activity.finish()
    }
}
