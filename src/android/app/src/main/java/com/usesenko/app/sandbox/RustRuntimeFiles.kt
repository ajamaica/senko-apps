package com.usesenko.app.sandbox

import org.json.JSONArray
import org.json.JSONObject
import java.io.Closeable
import java.io.File

/** Worker-only file view into the same store as guest shells. Checkout paths
 * expire at close; commit publishes base edits and reconciles mounted writes. */
class RustRuntimeFiles(
    rootfs: String, storage: String, nativeDirectory: String,
    mounts: List<RustDirectoryMount> = emptyList(), legacyAndroid: Boolean = false,
) : Closeable {
    data class Info(val path: String, val mode: Int, val size: Long, val modifiedSeconds: Long, val modifiedNanos: Long) {
        val isDirectory: Boolean get() = mode and 0xf000 == 0x4000
    }
    private var handle: Long
    init {
        val config = JSONObject().put("rootfs", rootfs).put("storage", storage)
            .put("native_directory", nativeDirectory).put("legacy_android", legacyAndroid)
            .put("create_mount_targets", true).put("mounts", JSONArray(mounts.map {
                JSONObject().put("source", it.source).put("target", it.target).put("read_only", it.readOnly)
            }))
        val reply = NativeRustRuntime.call(17, 0, config.toString().toByteArray(Charsets.UTF_8))
        check(reply.status == 0) { reply.error.ifEmpty { "Could not open Rust file view" } }
        handle = reply.session
    }
    fun stat(path: String, follow: Boolean = true): Info = info(JSONObject(operation(JSONObject()
        .put("op", "stat").put("path", path).put("follow", follow)).toString(Charsets.UTF_8)))
    fun list(path: String): List<Info> {
        val items = JSONArray(operation(JSONObject().put("op", "list").put("path", path)).toString(Charsets.UTF_8))
        return (0 until items.length()).map { info(items.getJSONObject(it)) }
    }
    fun read(path: String, offset: Long = 0, maximum: Int = 65536): ByteArray =
        operation(JSONObject().put("op", "read").put("path", path).put("offset", offset).put("maximum", maximum))
    fun path(path: String, writing: Boolean = false): File {
        val value = operation(JSONObject().put("op", "path").put("path", path).put("write", writing)).toString(Charsets.UTF_8)
        check(value.startsWith('/')) { "Invalid checkout path" }
        return File(value)
    }
    fun mkdir(path: String, parents: Boolean = true) { operation(JSONObject().put("op", "mkdir").put("path", path).put("parents", parents)) }
    fun remove(path: String, directory: Boolean = false) { operation(JSONObject().put("op", "remove").put("path", path).put("directory", directory)) }
    fun rename(old: String, new: String) { operation(JSONObject().put("op", "rename").put("old", old).put("new", new)) }
    fun commit() { operation(JSONObject().put("op", "commit")) }
    fun refresh() { operation(JSONObject().put("op", "refresh")) }
    @Synchronized override fun close() {
        if (handle == 0L) return
        val reply = NativeRustRuntime.call(19, handle, byteArrayOf())
        check(reply.status == 0) { reply.error.ifEmpty { "Could not close Rust file view" } }
        handle = 0
    }
    @Synchronized private fun operation(request: JSONObject): ByteArray {
        check(handle != 0L) { "File view is closed" }
        val reply = NativeRustRuntime.call(18, handle, request.toString().toByteArray(Charsets.UTF_8))
        check(reply.status == 0) { reply.error.ifEmpty { "Rust file operation failed" } }
        return reply.stdout
    }
    private fun info(value: JSONObject): Info {
        val modified = value.getJSONArray("modified")
        return Info(value.getString("path"), value.getInt("mode"), value.getLong("size"), modified.getLong(0), modified.getLong(1))
    }
}
