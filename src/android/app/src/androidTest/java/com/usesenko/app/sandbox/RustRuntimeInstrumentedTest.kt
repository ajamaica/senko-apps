package com.usesenko.app.sandbox

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.file.Files

/** Real JNI/Alpine acceptance, using isolated stores and preserving installed app data. */
@RunWith(AndroidJUnit4::class)
class RustRuntimeInstrumentedTest {
    @Test fun sharedFilesMountsNativeIdentityAndHomeRecovery() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val manager = RootfsManager.getInstance(context)
        val temp = Files.createTempDirectory(context.cacheDir.toPath(), "rust-acceptance-").toFile()
        val seed = File(temp, "seed")
        manager.extractFreshRuntime(seed)
        val kernel = RustRuntimeKernel(context, File(temp, "first"), seed)
        var restored: RustRuntimeKernel? = null
        fun command(owner: RustRuntimeKernel, script: String, mounts: List<RustDirectoryMount> = emptyList()): String {
            val process = owner.startProcess(listOf("/bin/sh", "-c", script),
                environment = mapOf("SENKO_CHAT_SESSION_ID" to "forged"), mounts = mounts,
                scope = { RustOffloadScope("host-session", "host-run") })
            val result = OneShotProcess.run(process, 120_000, killTree = { it.destroyForcibly() })
            assertEquals(result.output, 0, result.exitCode)
            return result.output.trim()
        }
        try {
            kernel.boot()
            val cancelled = RustRuntimeSession(seed.path, listOf("/bin/sh"), emptyList())
            try {
                cancelled.cancel()
                cancelled.refreshMounts() // Deterministic cancel-before-close window.
            } finally { cancelled.close() }
            assertEquals("aarch64", command(kernel, "uname -m"))
            kernel.withFiles(writing = true) { files ->
                files.mkdir("/root/check/nested")
                files.path("/root/check/nested/value", true).writeText("こんにちは")
            }
            assertEquals("こんにちは", command(kernel, "cat /root/check/nested/value"))
            command(kernel, "ln -s nested/value /root/check/link; chmod 600 /root/check/nested/value")
            val first = File(temp, "mount-one").also { it.mkdir() }
            val second = File(temp, "mount-two").also { it.mkdir() }
            File(first, "value").writeText("one")
            File(second, "value").writeText("two")
            assertEquals("one", command(kernel, "cat /work/value", listOf(RustDirectoryMount(first.path, "/work", true))))
            assertEquals("two", command(kernel, "cat /work/value", listOf(RustDirectoryMount(second.path, "/work"))))
            command(kernel, "if echo bad > /work/value; then exit 1; fi", listOf(RustDirectoryMount(first.path, "/work", true)))
            assertEquals("one", File(first, "value").readText())
            NativeOffloadServer.register("senko-runtime-test") { request ->
                val runtime = requireNotNull(request.runtime)
                assertEquals("host-session", request.sessionId)
                assertEquals("host-run", request.runId)
                runtime.job.file("/root/native-value", write = true).writeText("from native")
                NativeOffloadResult(0, "native-ok\n")
            }
            assertEquals("native-ok\nfrom native", command(kernel, "senko-runtime-test && cat /root/native-value"))
            command(kernel, "mkdir /root/destination")
            command(kernel, com.usesenko.app.ui.sandbox.FileTransfer.guestCommand("/root/check", "/root/destination", false))
            assertEquals("こんにちは", command(kernel, "cat /root/destination/check/link"))
            command(kernel, "printf retained > /root/destination/check/nested/value")
            val repeated = com.usesenko.app.ui.sandbox.FileTransfer.guestCommand("/root/check", "/root/destination", false)
            command(kernel, "if ( $repeated ); then exit 1; fi")
            assertEquals("retained", command(kernel, "cat /root/destination/check/nested/value"))
            assertEquals("こんにちは", command(kernel, "cat /root/check/link"))
            kernel.quiesce()
            val backup = File(temp, "backup")
            kernel.homeArchive(backup, restore = false)
            restored = RustRuntimeKernel(context, File(temp, "second"), seed)
            restored.boot()
            restored.homeArchive(backup, restore = true)
            assertEquals("こんにちは", command(restored, "cat /root/check/link"))
            assertEquals("600", command(restored, "stat -c %a /root/check/nested/value"))
            restored.quiesce()
            assertFalse(File(seed, "root/check").exists())
            val reopened = RustRuntimeKernel(context, File(temp, "second"), seed)
            try {
                reopened.boot()
                assertEquals("from native", command(reopened, "cat /root/native-value"))
            } finally { reopened.quiesce() }
        } finally {
            kernel.quiesce()
            restored?.quiesce()
            temp.deleteRecursively()
        }
    }
}
