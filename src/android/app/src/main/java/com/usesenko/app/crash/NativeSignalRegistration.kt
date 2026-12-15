package com.usesenko.app.crash

import android.util.Log
import java.io.File

/** Registers the existing native crash reporter once registration succeeds. */
object NativeCrashHandler {
    @Volatile private var registered = false

    // One thread at a time: two first calls at once would both reach the native install.
    @Synchronized
    fun install(logsDir: File) {
        if (registered) return
        try {
            System.loadLibrary("senko_crash_handler")
            logsDir.mkdirs()
            nativeInstall(logsDir.absolutePath)
            registered = true
            Log.i("NativeCrashHandler", "Crash reporting registered in ${logsDir.absolutePath}")
        } catch (failure: Throwable) {
            Log.w("NativeCrashHandler", "Native crash reporter registration failed", failure)
        }
    }

    // Name and owning class are fixed by the unchanged library's exported JNI ABI.
    private external fun nativeInstall(directory: String)
}
