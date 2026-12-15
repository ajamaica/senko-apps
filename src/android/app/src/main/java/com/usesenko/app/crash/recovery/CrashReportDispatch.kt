package com.usesenko.app.crash

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import androidx.core.content.FileProvider
import com.usesenko.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal object CrashReportDispatch {
    /** Where the report's zip is made: never the main thread, which the crash dialog calls from. */
    private val io: java.util.concurrent.Executor = Dispatchers.IO.asExecutor()
    private val mainThread = Handler(Looper.getMainLooper())

    /** Runs [work] on the IO threads and hands its result to [done] through [main]. */
    internal fun <T> offMain(work: () -> T, main: (Runnable) -> Unit = { mainThread.post(it) }, done: (Result<T>) -> Unit) {
        io.execute {
            val result = runCatching(work)
            main(Runnable { done(result) })
        }
    }

    /**
     * Makes the zip of [files] and hands it on by [method]. Saving always goes through [saveLauncher], the
     * system's save picker ([com.usesenko.app.main.CrashZipSaver]): the user picks where the report goes, and
     * nothing here writes to a shared folder by itself.
     */
    fun send(activity: Activity, files: List<File>, method: CrashReportMethod,
             saveLauncher: (File, () -> Unit) -> Unit, finished: () -> Unit) {
        offMain({ CrashReportFiles.archive(activity.applicationContext, files) }) { made ->
            if (activity.isFinishing || activity.isDestroyed) { made.getOrNull()?.delete(); finished(); return@offMain }
            made.onSuccess { zip -> deliver(activity, zip, method, saveLauncher, finished) }
                .onFailure { failure ->
                    // style: exception (System alerts, menus and lists: a toast with no screen; crash recovery, which the spec lists as system chrome)
                    Toast.makeText(activity, activity.getString(R.string.crash_freq_zip_failed, failure.message.orEmpty()), Toast.LENGTH_LONG).show()
                    finished()
                }
        }
    }

    private fun deliver(activity: Activity, zip: File, method: CrashReportMethod,
                        saveLauncher: (File, () -> Unit) -> Unit, finished: () -> Unit) {
        try {
            if (method == CrashReportMethod.SAVE) {
                saveLauncher(zip, finished)
                return
            }
            val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", zip)
            val subject = activity.getString(R.string.crash_freq_email_subject, SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US).format(Date()))
            fun share() {
                val target = Intent(Intent.ACTION_SEND).apply {
                    type = "application/zip"
                    putExtra(Intent.EXTRA_STREAM, uri)
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
                activity.startActivity(Intent.createChooser(target, activity.getString(R.string.crash_freq_share_chooser)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
            try {
                if (method == CrashReportMethod.EMAIL) {
                    val email = Intent(Intent.ACTION_SEND).apply {
                        type = "application/zip"
                        selector = Intent(Intent.ACTION_SENDTO).apply { data = Uri.parse("mailto:") }
                        putExtra(Intent.EXTRA_EMAIL, arrayOf("dev@senko.computer"))
                        putExtra(Intent.EXTRA_STREAM, uri)
                        putExtra(Intent.EXTRA_SUBJECT, subject)
                        putExtra(Intent.EXTRA_TEXT, activity.getString(R.string.crash_freq_email_body))
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    if (email.resolveActivity(activity.packageManager) != null) activity.startActivity(email) else share()
                } else share()
            } catch (_: Exception) { runCatching { share() } }
            Handler(Looper.getMainLooper()).postDelayed({ finished() }, 500)
        } catch (failure: Exception) {
            // style: exception (System alerts, menus and lists: a toast with no screen; crash recovery, which the spec lists as system chrome)
            Toast.makeText(activity, activity.getString(R.string.crash_freq_zip_failed, failure.message.orEmpty()), Toast.LENGTH_LONG).show()
            finished()
        }
    }
}
