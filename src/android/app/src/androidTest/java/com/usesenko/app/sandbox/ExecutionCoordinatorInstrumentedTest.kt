package com.usesenko.app.sandbox

import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.io.File
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Per-chat persistent shells through [ExecutionCoordinator]: mounts, results, ordering,
 * termination and isolation. Tests that run commands are skipped when the Linux runtime is
 * not booted. The kernel's boot state is taken as found; each test stops the shells it used
 * and removes the per-chat bind mounts its chats added.
 *
 * Android reports a command's exit status only as [ExecutionCoordinator.CommandResult.exitCode];
 * it adds no "(exit code: N)" marker to the output.
 *
 * The first boot after a fresh install also probes package mirrors, so it can take a while.
 */
@RunWith(AndroidJUnit4::class)
class ExecutionCoordinatorInstrumentedTest {
    private val context: Context = InstrumentationRegistry.getInstrumentation().targetContext
    private val usedSessions = mutableSetOf<String>()

    private fun runtimePackaged(): Boolean = listOf("alpine-minirootfs.tar.gz", "alpine-minirootfs.tar").any { name ->
        runCatching { context.assets.open(name).close() }.isSuccess
    }

    @Before
    fun prepare() {
        ExecutionCoordinator.stopCurrentCommand(null)
        ExecutionCoordinator.init(context)
        if (runtimePackaged()) runBlocking { SandboxKernel.boot(context) }
    }

    @After
    fun cleanUp() {
        ExecutionCoordinator.stopCurrentCommand(null)
        val folders = usedSessions.map { File(context.filesDir, "senko-sessions/$it").absolutePath }
        // Only the mounts that point into this test's chat folders; the kernel's own mounts stay.
        SandboxKernel.bindMounts.filterValues { host -> folders.any { host == it || host.startsWith("$it/") } }
            .keys.forEach(SandboxKernel::removeBindMount)
        folders.forEach { File(it).deleteRecursively() }
        File(context.filesDir, "senko-global/memory/shared.txt").delete()
    }

    private fun needsRuntime() = assumeTrue("the Linux runtime is not booted", SandboxKernel.isBooted)

    private suspend fun exec(session: String, command: String, timeout: Long = 600_000L, lines: ((String) -> Unit)? = null): ExecutionCoordinator.CommandResult {
        // Recorded first, so a run that throws still has its folder cleaned up.
        usedSessions += session
        return ExecutionCoordinator.execute(session, command, timeout, lineCallback = lines)
    }

    private fun run(session: String, command: String, timeout: Long = 600_000L, lines: ((String) -> Unit)? = null): ExecutionCoordinator.CommandResult {
        needsRuntime()
        return runBlocking { exec(session, command, timeout, lines) }
    }

    private fun sessionFolder(session: String, name: String) = File(context.filesDir, "senko-sessions/$session/$name")

    // Mounting

    @Test
    fun workspaceWritesLandInTheChatFolder() {
        assertEquals(0, run("session-mount-test", "echo hello > /var/senko/workspace/mount-test.txt").exitCode)
        assertEquals("hello", File(sessionFolder("session-mount-test", "workspace"), "mount-test.txt").readText().trim())
    }

    @Test
    fun chatKeepsItsShell() {
        assertEquals(0, run("session-X", "export SENKO_TEST_VALUE=retained").exitCode)
        val output = run("session-X", "echo \"\$SENKO_TEST_VALUE\"").output
        assertTrue(output, output.contains("retained"))
    }

    @Test
    fun guestSeesEveryMountedFolder() {
        listOf("attachments", "offloads", "workspace", "browser", "memory", "skills").forEach { name ->
            assertEquals(name, 0, run("session-mounts", "test -d /var/senko/$name").exitCode)
        }
    }

    @Test
    fun hostFoldersAreCreated() {
        run("session-dirs-test", "echo test")
        listOf("attachments", "offloads", "workspace", "browser").forEach { name ->
            assertTrue(name, sessionFolder("session-dirs-test", name).isDirectory)
        }
        listOf("memory", "skills").forEach { name -> assertTrue(name, File(context.filesDir, "senko-global/$name").isDirectory) }
    }

    // Results

    @Test
    fun successfulCommand() {
        val result = run("session-results", "echo hello world")
        assertEquals(0, result.exitCode)
        assertTrue(result.output.contains("hello world"))
    }

    @Test
    fun failingCommandReportsItsExitCode() {
        assertEquals(1, run("session-results", "false").exitCode)
    }

    @Test
    fun timeoutEndsWith124() {
        assertEquals(124, run("session-timeout", "sleep 60", timeout = 2_000).exitCode)
    }

    @Test
    fun linesAreStreamed() {
        val lines = mutableListOf<String>()
        run("session-lines", "echo one; echo two", lines = { synchronized(lines) { lines += it } })
        assertTrue(lines.toString(), lines.size >= 2)
        assertTrue(lines.toString(), lines.contains("one") && lines.contains("two"))
    }

    // Ordering within one chat

    @Test
    fun commandsInOneChatRunOneAfterAnother() {
        needsRuntime()
        runBlocking {
            var firstEnded = 0L
            var secondEnded = 0L
            val first = async { exec("session-serial", "sleep 1; echo first").also { firstEnded = System.nanoTime() } }
            delay(50)
            val secondStarted = System.nanoTime()
            val second = async { exec("session-serial", "echo second").also { secondEnded = System.nanoTime() } }
            assertEquals(0, first.await().exitCode)
            val quick = second.await()
            assertEquals(0, quick.exitCode)
            // Run alone, "echo second" takes well under a second; queued behind the sleep it ends after it.
            assertTrue("second ended before the first", secondEnded >= firstEnded)
            assertTrue("second did not wait for the first", (secondEnded - secondStarted) / 1_000_000 >= 900)
        }
    }

    // Termination

    @Test
    fun terminatingAChatResetsItsShellButKeepsFiles() {
        run("session-terminate", "export SENKO_TEST_VALUE=old; echo kept > /var/senko/workspace/keep.txt")
        ExecutionCoordinator.sessionDidTerminate("session-terminate")
        val result = run("session-terminate", "test -z \"\$SENKO_TEST_VALUE\" && cat /var/senko/workspace/keep.txt")
        assertEquals(result.output, 0, result.exitCode)
        assertTrue(result.output.contains("kept"))
    }

    @Test
    fun terminatingAnotherChatLeavesThisOneAlone() {
        run("session-keep", "export SENKO_TEST_VALUE=kept")
        ExecutionCoordinator.sessionDidTerminate("session-other")
        assertTrue(run("session-keep", "echo \"\$SENKO_TEST_VALUE\"").output.contains("kept"))
    }

    @Test
    fun terminatingAnUnknownChatIsHarmless() {
        ExecutionCoordinator.sessionDidTerminate("any-session")
    }

    @Test
    fun stoppingWhenIdleIsHarmless() {
        ExecutionCoordinator.stopCurrentCommand()
    }

    // Isolation

    @Test
    fun workspacesArePrivateToEachChat() {
        run("session-iso-A", "echo 'from A' > /var/senko/workspace/test.txt")
        assertTrue(run("session-iso-A", "cat /var/senko/workspace/test.txt").output.contains("from A"))
        assertFalse(run("session-iso-B", "ls /var/senko/workspace/").output.contains("test.txt"))
        assertTrue(run("session-iso-A", "cat /var/senko/workspace/test.txt").output.contains("from A"))
    }

    @Test
    fun memoryIsSharedBetweenChats() {
        run("session-global-A", "echo shared > /var/senko/memory/shared.txt")
        assertTrue(run("session-global-B", "cat /var/senko/memory/shared.txt").output.contains("shared"))
    }
}
