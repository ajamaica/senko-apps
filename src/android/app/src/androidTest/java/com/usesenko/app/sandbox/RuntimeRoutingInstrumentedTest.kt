package com.usesenko.app.sandbox

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.tools.FileEditTool
import com.usesenko.app.tools.FileReadTool
import com.usesenko.app.tools.FileWriteTool
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

/** Production coordinators and tools in the instrumentation app's own sandbox. */
@RunWith(AndroidJUnit4::class)
class RuntimeRoutingInstrumentedTest {
    @Test fun persistentChatsToolsTimeoutAndResetShareTheActiveStore() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        ExecutionCoordinator.init(context)
        SandboxKernel.boot(context)
        val first = UUID.randomUUID().toString()
        val second = UUID.randomUUID().toString()
        suspend fun command(session: String, script: String): String {
            val result = ExecutionCoordinator.execute(session, script, timeout = 30_000)
            assertEquals(result.output, 0, result.exitCode)
            return result.output.trim()
        }
        fun json(vararg values: Pair<String, String>) = JSONObject(mapOf(*values)).toString()
        try {
            command(first, "export CHECK=first; printf one > /var/senko/workspace/value")
            command(second, "export CHECK=second; printf two > /var/senko/workspace/value")
            assertEquals("first:one", command(first, "printf '%s:' \"\$CHECK\"; cat /var/senko/workspace/value"))
            assertEquals("second:two", command(second, "printf '%s:' \"\$CHECK\"; cat /var/senko/workspace/value"))
            val path = "/root/routing-check/nested/value"
            val write = FileWriteTool.execute(json("path" to path, "content" to "before"), first, context)
            assertTrue(write.output, write.success)
            val edit = FileEditTool.execute(json("path" to path, "old_string" to "before", "new_string" to "after"), second, context)
            assertTrue(edit.output, edit.success)
            assertEquals("after", command(first, "cat $path"))
            val read = FileReadTool.execute(json("path" to "/var/senko/workspace/value"), second, context)
            assertTrue(read.output, read.success)
            assertTrue(read.output, read.output.contains("two"))
            val timedOut = ExecutionCoordinator.execute(first, "sleep 30", timeout = 100)
            assertEquals(124, timedOut.exitCode)
            assertEquals("alive", command(first, "printf alive"))
            val backup = SandboxKernel.reset(context, keepUserData = true)
            assertNotNull(backup)
            // The backup the reset returns is still on disk, where the reset says it is.
            val backups = File(context.filesDir, "runtime-backups")
            assertEquals(backups, backup!!.parentFile)
            assertTrue(backup.isDirectory)
            assertTrue(File(backup, "root.tar").length() > 0)
            // It carries the mark written last, and is the backup the environment page is offered.
            assertTrue(File(backup, "complete").isFile)
            assertEquals(backup, SandboxKernel.homeBackup(context))
            assertEquals("after", command(first, "cat $path"))
            assertFalse(File(RootfsManager.getInstance(context).rootfsDir, path.trimStart('/')).exists())
            SandboxKernel.reset(context, keepUserData = false)
            assertEquals("reset", command(first, "test ! -e $path && printf reset"))
            // A reset that keeps nothing leaves an earlier backup alone, so it can still be restored.
            assertTrue(File(backup, "root.tar").isFile)
            SandboxKernel.restoreHome(context, requireNotNull(backup))
            assertEquals("after", command(first, "cat $path"))
            // Restoring does not use the backup up, and the next reset with a backup replaces it.
            assertTrue(File(backup, "root.tar").isFile)
            val newer = requireNotNull(SandboxKernel.reset(context, keepUserData = true))
            assertNotEquals(backup, newer)
            assertFalse(backup.exists())
            assertEquals(listOf(newer), backups.listFiles()!!.toList())
            assertTrue(File(newer, "root.tar").length() > 0)
            assertEquals(newer, SandboxKernel.homeBackup(context))
            assertEquals("after", command(first, "cat $path"))
        } finally { ExecutionCoordinator.stopCurrentCommand(); SandboxKernel.runtime.checkpoint() }
    }
}
