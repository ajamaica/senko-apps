package com.usesenko.app.widget

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.sandbox.*
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class LongTaskCancellationTest {
    @Test fun nativeTaskSurvivesThirtySecondsThenStopsPromptly() = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = Files.createTempDirectory(context.cacheDir.toPath(), "native-cancel-").toFile()
        val seed = File(dir, "seed")
        RootfsManager.getInstance(context).extractFreshRuntime(seed)
        val kernel = RustRuntimeKernel(context, File(dir, "runtime"), seed)
        val entered = CountDownLatch(1)
        val ended = CountDownLatch(1)
        NativeOffloadServer.register("senko-test-long-task") {
            entered.countDown()
            try { CountDownLatch(1).await(90, TimeUnit.SECONDS) }
            finally { ended.countDown() }
            NativeOffloadResult(0, "done")
        }
        val sid = "long-task-test-${java.util.UUID.randomUUID()}"
        try {
            kernel.boot()
            val process = kernel.startProcess(listOf("/bin/sh", "-c", "exec /usr/local/bin/senko-test-long-task"), scope = { RustOffloadScope(sid) })
            assertTrue("Native task should start", entered.await(10, TimeUnit.SECONDS))
            assertFalse("Task should remain active beyond 30 seconds", ended.await(31, TimeUnit.SECONDS))
            NativeOffloadServer.cancelSession(sid)
            assertTrue("Stop should interrupt native work", ended.await(2, TimeUnit.SECONDS))
            process.destroyForcibly()
            assertTrue(process.waitFor(5, TimeUnit.SECONDS))
        } finally { kernel.quiesce(); dir.deleteRecursively() }
    }
}
