package com.usesenko.app.sandbox

import com.usesenko.app.office.DocsGuestPaths
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList

/** Assigned by the app's session owner, never parsed from guest argv or env. */
data class RustOffloadScope(
    val sessionId: String?,
    val runId: String? = null,
    val mounts: List<RustDirectoryMount> = emptyList(),
    val backgroundCheck: Boolean = false,
)

class RustOffloadContext internal constructor(val scope: RustOffloadScope, val job: RustRuntimeJob) {
    fun request(native: RustNativeRequest): NativeOffloadRequest {
        val environment = native.env.filter { '=' in it }.associate { it.substringBefore('=') to it.substringAfter('=') }.toMutableMap()
        for (key in listOf("SENKO_CHAT_SESSION_ID", "SENKO_SESSION_ID", "SENKO_RUN_ID")) environment.remove(key)
        scope.sessionId?.let { environment["SENKO_CHAT_SESSION_ID"] = it; environment["SENKO_SESSION_ID"] = it }
        scope.runId?.let { environment["SENKO_RUN_ID"] = it }
        return NativeOffloadRequest(
            pid = native.pid.toInt(), argv = listOf(native.handler) + native.args.drop(1), env = environment,
            cwd = native.cwd, sessionId = scope.sessionId, runId = scope.runId, runtime = this,
        )
    }
    /** Explicit callbacks carry this job into document/image workers and coroutines. */
    fun layout(): DocsGuestPaths.Layout {
        val roots = CopyOnWriteArrayList<File>()
        val locked = scope.mounts.filter { it.readOnly }.map { File(it.source).absoluteFile }
        fun remember(file: File): File {
            val root = (if (file.isDirectory) file else requireNotNull(file.parentFile)).absoluteFile
            if (root !in roots) roots.add(root)
            return file
        }
        return DocsGuestPaths.Layout(
            lookup = { path -> remember(job.file(path)) }, roots = roots, lockedRoots = locked,
            lockedGuest = { path -> scope.mounts.filter { path == it.target || path.startsWith(it.target + "/") }.maxByOrNull { it.target.length }?.readOnly == true },
        ).apply {
            nativeOutput = { path ->
                val parent = path.substringBeforeLast('/').ifEmpty { "/" }
                val directory = remember(job.file(parent, write = true))
                File(directory, path.substringAfterLast('/'))
            }
        }
    }
}
