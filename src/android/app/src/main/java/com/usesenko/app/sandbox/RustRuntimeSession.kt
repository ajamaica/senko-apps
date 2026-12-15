package com.usesenko.app.sandbox

import androidx.annotation.Keep
import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.nio.ByteBuffer
import java.nio.ByteOrder

@Keep
class RustRuntimeReply(
    val status: Int, val code: Int, val session: Long, val value: Long,
    val stdoutLength: Int, val stderrLength: Int, val bytes: ByteArray,
) {
    val stdout: ByteArray get() = bytes.copyOfRange(0, stdoutLength)
    val stderr: ByteArray get() = bytes.copyOfRange(stdoutLength, stdoutLength + stderrLength)
    val error: String get() = bytes.copyOfRange(stdoutLength + stderrLength, bytes.size).toString(Charsets.UTF_8)
}

@Keep
internal object NativeRustRuntime {
    init { System.loadLibrary("senko_core_jni") }
    external fun call(action: Int, session: Long, input: ByteArray): RustRuntimeReply
    external fun cancel(session: Long)
}
/**
 * [appOwned]: an app folder (memory, skills, shared, mcp-servers, a chat's folders), not one the
 * user connected. The runtime removes host links in it that could leave it, on attach and refresh.
 */
data class RustDirectoryMount(val source: String, val target: String, val readOnly: Boolean = true, val appOwned: Boolean = false) {
    /** The mount as the runtime's JSON config takes it. */
    fun toJson(): JSONObject = JSONObject().put("source", source).put("target", target).put("read_only", readOnly).put("app_owned", appOwned)
}
data class RustNativeCommand(val path: String, val handler: String)
data class RustNativeRequest(val id: Long, val pid: Long, val handler: String, val args: List<String>, val env: List<String>, val cwd: String)
/** EXTERNAL: the host's network without the device itself (no loopback or link-local destination but the session's own servers). */
enum class RustNetworkPolicy { DISABLED, LOOPBACK, HOST, EXTERNAL }

/**
 * What a confined session (a Code project's shell) may change and see, as guest paths: the runtime resolves every path
 * first and the longest root containing it decides; anything under no root is read-only (senko_runtime.h, `confinement`).
 */
data class RustConfinement(
    val writable: List<String>, val readable: List<String> = emptyList(), val hidden: List<String> = emptyList(),
    /** Each repository's `.git/config`, `hooks` and `info` inside the writable roots read-only, `.git` kept in place. */
    val protectGit: Boolean = false,
)
enum class RustNativeState { RUNNING, STOPPED, FINISHED }

/** Serialized runtime operations used by the process loop and native workers. */
interface RustRuntimeTransport : Closeable {
    fun step(): RustRuntimeReply
    fun write(bytes: ByteArray): Int
    fun endInput()
    fun resize(columns: Int, rows: Int)
    fun renewBudget()
    fun checkpoint()
    fun refreshMounts()
    fun cancel()
    fun nextNativeRequest(): RustNativeRequest?
    fun readNativeInput(job: Long, maximum: Int = 65536): RustRuntimeReply
    fun writeNativeOutput(job: Long, descriptor: Int, bytes: ByteArray): RustRuntimeReply
    fun nativePath(job: Long, path: String, write: Boolean = false): String
    fun abortNative(job: Long, exitCode: Int = 1): Boolean
    fun completeNative(job: Long, exitCode: Int): Boolean
    fun nativeState(job: Long): RustNativeState
}

/** Shared interpreter session. Call from a worker, never the UI thread.
 * Supply a trusted ARM64 rootfs and optional app-owned durable storage directory.
 */
class RustRuntimeSession(
    rootfs: String, args: List<String>, env: List<String>,
    columns: Int? = null, rows: Int = 24, storage: String? = null, legacyAndroid: Boolean = false,
    mounts: List<RustDirectoryMount> = emptyList(),
    nativeCommands: List<RustNativeCommand> = emptyList(), nativeDirectory: String? = null,
    createMountTargets: Boolean = false, network: RustNetworkPolicy = RustNetworkPolicy.DISABLED,
    confinement: RustConfinement? = null,
) : RustRuntimeTransport {
    @Volatile private var handle: Long = 0

    init {
        require(columns == null || columns in 1..65535 && rows in 1..65535)
        val config = JSONObject().put("rootfs", rootfs).put("args", JSONArray(args))
            .put("env", JSONArray(env)).put("stdin", true)
            .put("create_mount_targets", createMountTargets).put("network", network.name.lowercase(java.util.Locale.ROOT))
        if (nativeDirectory != null) config.put("native_directory", nativeDirectory)
        if (storage != null) config.put("storage", storage)
        if (legacyAndroid) config.put("legacy_android", true)
        if (mounts.isNotEmpty()) config.put("mounts", JSONArray(mounts.map(RustDirectoryMount::toJson)))
        if (nativeCommands.isNotEmpty()) config.put("native_commands", JSONArray(nativeCommands.map {
            JSONObject().put("path", it.path).put("handler", it.handler)
        }))
        if (columns != null) config.put("terminal", JSONArray(listOf(columns, rows)))
        if (confinement != null) config.put("confinement", JSONObject().put("writable", JSONArray(confinement.writable))
            .put("readable", JSONArray(confinement.readable)).put("hidden", JSONArray(confinement.hidden))
            .put("protect_git", confinement.protectGit))
        val reply = NativeRustRuntime.call(1, 0, config.toString().toByteArray(Charsets.UTF_8))
        check(reply.status == 0) { reply.error.ifEmpty { "Could not create Rust runtime session" } }
        handle = reply.session
    }

    /** READY=0: schedule another slice; WAITING=1: wait for input/readiness then retry.
     * EXITED=2: code is guest status; ERROR=3 or CANCELLED=4: drain output then close.
     * Preserve both output streams even when the slice fails.
     */
    @Synchronized override fun step(): RustRuntimeReply = call(2)

    /** Accepted byte count; callers retain and retry any remainder. Max chunk 64 KiB. */
    @Synchronized override fun write(bytes: ByteArray): Int {
        require(bytes.size <= 65536)
        val reply = call(3, bytes)
        check(reply.status == 0) { reply.error }
        return reply.value.toInt()
    }

    @Synchronized override fun endInput() { check(call(4).status == 0) }
    @Synchronized override fun resize(columns: Int, rows: Int) {
        require(columns in 1..65535 && rows in 1..65535)
        val reply = call(5, byteArrayOf(columns.toByte(), (columns shr 8).toByte(), rows.toByte(), (rows shr 8).toByte()))
        check(reply.status == 0) { reply.error }
    }
    @Synchronized override fun refreshMounts() {
        if (handle == 0L) return
        val reply = call(13)
        // A cancelled owner is closing; it must not block another command's launch.
        check(reply.status == 0 || reply.status == 4) { reply.error }
    }
    @Synchronized override fun renewBudget() {
        val reply = call(16)
        check(reply.status == 0) { reply.error }
    }
    @Synchronized override fun checkpoint() {
        if (handle == 0L) return
        val reply = call(7)
        check(reply.status == 0) { reply.error }
    }
    override fun cancel() { NativeRustRuntime.cancel(handle) }
    @Synchronized override fun nextNativeRequest(): RustNativeRequest? {
        val reply = call(8)
        if (reply.status == 1 || reply.status == 4) return null
        check(reply.status == 0) { reply.error }
        val json = JSONObject(reply.stdout.toString(Charsets.UTF_8))
        fun strings(name: String): List<String> = json.getJSONArray(name).let { array -> (0 until array.length()).map { array.getString(it) } }
        return RustNativeRequest(json.getLong("id"), json.getLong("pid"), json.getString("handler"), strings("args"), strings("env"), json.getString("cwd"))
    }
    /** READY stdout is native stdin data; empty READY means EOF. */
    @Synchronized override fun readNativeInput(job: Long, maximum: Int): RustRuntimeReply {
        require(maximum in 1..65536)
        return call(9, ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN).putLong(job).putInt(maximum).array())
    }
    /** READY value is accepted bytes; retain and retry the remainder. */
    @Synchronized override fun writeNativeOutput(job: Long, descriptor: Int, bytes: ByteArray): RustRuntimeReply {
        require(descriptor in 1..2 && bytes.size <= 65527)
        return call(10, ByteBuffer.allocate(9 + bytes.size).order(ByteOrder.LITTLE_ENDIAN).putLong(job).put(descriptor.toByte()).put(bytes).array())
    }
    @Synchronized override fun nativePath(job: Long, path: String, write: Boolean): String {
        val payload = JSONObject().put("job", job).put("path", path).put("write", write)
        val reply = call(14, payload.toString().toByteArray(Charsets.UTF_8))
        check(reply.status == 0) { reply.error }
        return reply.stdout.toString(Charsets.UTF_8)
    }
    @Synchronized override fun abortNative(job: Long, exitCode: Int): Boolean {
        require(exitCode in 1..255)
        val reply = call(15, ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN).putLong(job).put(exitCode.toByte()).array())
        if (reply.status == 4) return false
        check(reply.status == 0) { reply.error }
        return true
    }
    @Synchronized override fun completeNative(job: Long, exitCode: Int): Boolean {
        require(exitCode in 0..255)
        val reply = call(11, ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN).putLong(job).put(exitCode.toByte()).array())
        if (reply.status == 4) return false
        check(reply.status == 0) { reply.error }
        return true
    }
    @Synchronized override fun nativeState(job: Long): RustNativeState {
        val reply = call(12, ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(job).array())
        if (reply.status == 4) return RustNativeState.FINISHED
        check(reply.status == 0) { reply.error }
        return if (reply.value == 2L) RustNativeState.STOPPED else RustNativeState.RUNNING
    }
    @Synchronized override fun close() {
        if (handle != 0L) {
            NativeRustRuntime.cancel(handle)
            val reply = NativeRustRuntime.call(6, handle, byteArrayOf())
            check(reply.status == 0) { reply.error.ifEmpty { "Runtime checkpoint failed; retry close" } }
            handle = 0
        }
    }
    private fun call(action: Int, input: ByteArray = byteArrayOf()): RustRuntimeReply {
        check(handle != 0L) { "Runtime session is closed" }
        return NativeRustRuntime.call(action, handle, input)
    }
}
