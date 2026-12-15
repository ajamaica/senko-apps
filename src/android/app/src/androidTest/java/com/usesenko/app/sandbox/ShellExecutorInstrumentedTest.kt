package com.usesenko.app.sandbox

import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * One-shot guest commands through [ShellExecutor]. Commands need the packaged Linux runtime;
 * without it those tests are skipped by assumption. The kernel's boot state is taken as found
 * (its booted flag cannot be reset from outside), and only what a test adds is removed again.
 * The first boot after a fresh install also probes package mirrors, so it can take a while.
 */
@RunWith(AndroidJUnit4::class)
class ShellExecutorInstrumentedTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
    private val addedKernelKeys = mutableListOf<String>()

    private fun runtimePackaged(): Boolean {
        val names = context.assets.list("").orEmpty()
        return "alpine-minirootfs.tar.gz" in names || "alpine-minirootfs.tar" in names
    }

    @Before
    fun bootWhenPackaged() {
        if (runtimePackaged()) runBlocking { SandboxKernel.boot(context) }
    }

    @After
    fun removeTestEnvironment() {
        addedKernelKeys.forEach { SandboxKernel.customEnvironment.remove(it) }
    }

    private fun needsRuntime() = assumeTrue("the Linux runtime is not booted", SandboxKernel.isBooted)

    private fun run(
        command: String,
        timeout: Long = 600_000L,
        environment: Map<String, String> = emptyMap(),
        lines: ((String) -> Unit)? = null,
    ): ShellExecutor.ShellResult {
        needsRuntime()
        return runBlocking { ShellExecutor.execute(context, command, timeout, environment, lines) }
    }

    /** A successful command whose whole output, trimmed, is [expected]. */
    private fun assertPrints(expected: String, result: ShellExecutor.ShellResult) {
        assertEquals(result.output, 0, result.exitCode)
        assertEquals(expected, result.output.trim())
    }

    // Basic execution

    @Test
    fun echo() {
        val result = run("echo hello")
        assertPrints("hello", result)
        assertTrue(result.durationMs >= 0)
    }

    @Test
    fun severalLines() {
        val result = run("echo line1; echo line2; echo line3")
        assertEquals(0, result.exitCode)
        assertEquals(listOf("line1", "line2", "line3"), result.output.trim().lines())
    }

    @Test
    fun exitCodeIsPassedThrough() {
        assertEquals(42, run("exit 42").exitCode)
    }

    @Test
    fun stderrIsMergedIntoOutput() {
        val output = run("echo out; echo err >&2").output
        assertTrue(output, output.contains("out"))
        assertTrue(output, output.contains("err"))
    }

    // Environment

    @Test
    fun perCallEnvironment() {
        assertPrints("test_value", run("echo \$MY_VAR", environment = mapOf("MY_VAR" to "test_value")))
    }

    @Test
    fun kernelEnvironment() {
        needsRuntime()
        SandboxKernel.customEnvironment["KERNEL_VAR"] = "kernel_value"
        addedKernelKeys += "KERNEL_VAR"
        assertPrints("kernel_value", run("echo \$KERNEL_VAR"))
    }

    // Filesystem

    @Test
    fun resolverConfigurationNamesAServer() {
        // The servers follow the active network (8.8.8.8 / 8.8.4.4 only without one), so only the shape is fixed.
        val result = run("cat /etc/resolv.conf")
        assertEquals(0, result.exitCode)
        assertTrue(result.output, result.output.lines().any { it.trim().startsWith("nameserver ") })
    }

    @Test
    fun rootListing() {
        val result = run("ls /")
        assertEquals(0, result.exitCode)
        assertTrue(result.output.contains("bin"))
        assertTrue(result.output.contains("etc"))
    }

    @Test
    fun writeAndReadTmp() {
        val result = run("echo 'test content' > /tmp/test.txt && cat /tmp/test.txt")
        assertEquals(0, result.exitCode)
        assertTrue(result.output.contains("test content"))
    }

    @Test
    fun senkoFoldersAreMounted() {
        val result = run("ls /var/senko/")
        assertEquals(0, result.exitCode)
        assertTrue(result.output, result.output.contains("workspace"))
        assertTrue(result.output, result.output.contains("attachments"))
    }

    // Line callback

    @Test
    fun linesArriveInOrder() {
        val lines = mutableListOf<String>()
        assertEquals(0, run("echo a; echo b; echo c", lines = { lines += it }).exitCode)
        assertEquals(listOf("a", "b", "c"), lines)
    }

    @Test
    fun silentCommandDeliversNoLines() {
        val lines = mutableListOf<String>()
        assertEquals(0, run("true", lines = { lines += it }).exitCode)
        assertTrue(lines.isEmpty())
    }

    // Timeout

    @Test
    fun slowCommandTimesOut() {
        val result = run("sleep 60", timeout = 2_000)
        assertEquals(124, result.exitCode)
        assertTrue(result.output, result.output.contains("timed out"))
        assertTrue(result.durationMs < 10_000)
    }

    @Test
    fun fastCommandFinishesInsideItsTimeout() {
        val result = run("echo fast", timeout = 30_000)
        assertEquals(0, result.exitCode)
        assertEquals("fast", result.output.trim())
    }

    // Process tracking (no runtime needed)

    @Test
    fun noProcessWhenIdle() {
        assertNull(ShellExecutor.currentProcess)
    }

    @Test
    fun destroyingWhenIdleIsHarmless() {
        ShellExecutor.destroyCurrent()
        assertNull(ShellExecutor.currentProcess)
    }

    // Shell features

    @Test
    fun shellFeatures() {
        listOf(
            "echo 'hello world' | wc -w" to "2",
            "echo \$(echo nested)" to "nested",
            "for i in 1 2 3; do echo \$i; done" to "1\n2\n3",
        ).forEach { (command, expected) ->
            val result = run(command)
            assertEquals(command, 0, result.exitCode)
            assertEquals(command, expected, result.output.trim())
        }
        val which = run("which sh")
        assertEquals(0, which.exitCode)
        assertFalse(which.output.trim().isEmpty())
    }

    // Errors

    @Test
    fun unknownCommandFails() {
        assertNotEquals(0, run("nonexistent_command_xyz").exitCode)
    }

    @Test
    fun syntaxErrorFails() {
        assertNotEquals(0, run("if then").exitCode)
    }
}
