package com.usesenko.app.sandbox

/** Values exchanged between a registered native command and its runtime owner. */
data class NativeOffloadRequest(
    val pid: Int,
    val argv: List<String>,
    val env: Map<String, String>,
    val cwd: String,
    val sessionId: String? = null,
    val runId: String? = null,
    val runtime: RustOffloadContext? = null,
)

data class NativeOffloadResult(val exitCode: Int, val output: String)

fun interface NativeOffloadHandler {
    fun handle(request: NativeOffloadRequest): NativeOffloadResult
}
