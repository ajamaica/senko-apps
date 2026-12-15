package com.usesenko.app.sandbox

import com.usesenko.app.office.DocsGuestPaths
import com.usesenko.app.sandbox.offload.OffloadSession
import org.junit.Assert.*
import org.junit.Test
import java.nio.file.Files
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class RustOffloadContextTest {
    private class Paths(val root: File) : RustRuntimeTransport {
        val accesses = java.util.concurrent.CopyOnWriteArrayList<Pair<String, Boolean>>()
        override fun nativeState(job: Long) = RustNativeState.RUNNING
        override fun nativePath(job: Long, path: String, write: Boolean): String {
            accesses.add(path to write)
            val file = File(root, path.removePrefix("/"))
            require(write || file.exists()) { "Guest path missing" }
            return file.absolutePath
        }
        override fun step(): RustRuntimeReply = error("unused")
        override fun write(bytes: ByteArray): Int = error("unused")
        override fun endInput() {}
        override fun resize(columns: Int, rows: Int) {}
        override fun renewBudget() {}
        override fun checkpoint() {}
        override fun refreshMounts() {}
        override fun cancel() {}
        override fun nextNativeRequest(): RustNativeRequest? = null
        override fun readNativeInput(job: Long, maximum: Int): RustRuntimeReply = error("unused")
        override fun writeNativeOutput(job: Long, descriptor: Int, bytes: ByteArray): RustRuntimeReply = error("unused")
        override fun abortNative(job: Long, exitCode: Int) = false
        override fun completeNative(job: Long, exitCode: Int) = false
        override fun close() {}
    }
    private val native = RustNativeRequest(1, 2, "senko-docs", listOf("forged-handler", "list"),
        listOf("SENKO_CHAT_SESSION_ID=forged", "SENKO_SESSION_ID=forged", "SENKO_RUN_ID=forged", "LANG=C"), "/tmp")

    @Test fun host_scope_and_handler_win_over_guest_identity_strings() {
        val root = Files.createTempDirectory("runtime-scope").toFile()
        try {
            val id = "0f8fad5b-d9cb-469f-a165-70867728950e"
            File(root, "senko-sessions/$id").mkdirs()
            val job = RustRuntimeJob(Paths(root), native)
            val context = RustOffloadContext(RustOffloadScope(id, "host-run"), job)
            val request = context.request(native)
            assertEquals(listOf("senko-docs", "list"), request.argv)
            assertEquals(id, request.sessionId); assertEquals("host-run", request.runId)
            assertEquals(id, request.env["SENKO_CHAT_SESSION_ID"])
            assertEquals(id, request.env["SENKO_SESSION_ID"])
            assertEquals("host-run", request.env["SENKO_RUN_ID"])
            assertEquals("C", request.env["LANG"])
            assertEquals(OffloadSession.Origin.Shell(id), OffloadSession.originOf(request.copy(sessionId = "forged"), root))
            val terminal = RustOffloadContext(RustOffloadScope(null), job).request(native)
            assertFalse(terminal.env.containsKey("SENKO_CHAT_SESSION_ID"))
            assertFalse(terminal.env.containsKey("SENKO_SESSION_ID"))
            assertFalse(terminal.env.containsKey("SENKO_RUN_ID"))
            assertEquals(OffloadSession.Origin.Shell(null), OffloadSession.originOf(terminal, root))
        } finally { root.deleteRecursively() }
    }
    @Test fun explicit_file_context_crosses_worker_threads_and_preserves_locked_mount_checks() {
        val root = Files.createTempDirectory("runtime-paths").toFile().canonicalFile
        val pool = Executors.newSingleThreadExecutor()
        try {
            File(root, "tmp").mkdirs(); File(root, "tmp/input").writeText("guest")
            File(root, "locked").mkdirs()
            val backend = Paths(root)
            val context = RustOffloadContext(RustOffloadScope(null, mounts = listOf(RustDirectoryMount(File(root, "locked").path, "/locked"))), RustRuntimeJob(backend, native))
            val layout = context.layout()
            pool.submit {
                assertEquals(File(root, "tmp/input"), DocsGuestPaths.hostFile("/tmp/input", layout))
                assertEquals(File(root, "tmp/output"), DocsGuestPaths.outputFile("/tmp/output", layout))
            }.get(2, TimeUnit.SECONDS)
            assertTrue(backend.accesses.contains("/tmp/input" to false))
            assertTrue(backend.accesses.contains("/tmp" to true))
            assertThrows(com.usesenko.app.office.core.DocsCommand.Refused::class.java) { DocsGuestPaths.outputFile("/locked/output", layout) }
            assertFalse(backend.accesses.any { it.first.startsWith("/locked") })
            assertThrows(IllegalArgumentException::class.java) { DocsGuestPaths.hostFile(File(root, "tmp/input").absolutePath, layout) }
        } finally { pool.shutdownNow(); root.deleteRecursively() }
    }
}
