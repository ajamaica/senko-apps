package com.usesenko.app.code

import android.app.job.JobScheduler
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeLanguageService
import com.usesenko.app.code.core.CodeLspKeepAwake
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.senko.CodeProjectSettingsStore
import com.usesenko.app.code.ui.CodeServerStartCard
import com.usesenko.app.office.editor.onMain
import com.usesenko.app.office.editor.waitFor
import java.io.File
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Fix round 1 (Important 1): the real keep-awake holder on emulator-5614. A hold is confirmed only from the job's
 * `onStartJob` (a scheduled job is not a held process); ending the last hold finishes the job; a hold whose job never
 * starts leaves the service unconfirmed, and the service then stops its servers at once (with the machine-side wait),
 * long before the 30 s limit, measured on an injected clock.
 */
@RunWith(AndroidJUnit4::class)
class CodeLspKeepAwakeDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val base = File(context.cacheDir, "keepawake-${UUID.randomUUID()}").apply { mkdirs() }
    private val services = mutableListOf<CodeLanguageService>()

    @After fun tearDown() {
        onMain { services.forEach { it.close() } }
        base.deleteRecursively()
    }

    private fun pending(): Boolean = context.getSystemService(JobScheduler::class.java)!!.allPendingJobs.isNotEmpty() &&
        context.getSystemService(JobScheduler::class.java)!!.allPendingJobs.any { it.service.className.endsWith("CodeLspKeepAwake\$Job") }

    @Test fun realHoldIsConfirmedFromOnStartJobAndEndsTheJob() {
        val hold = onMain { CodeLspKeepAwake.holder(context).hold {} }
        assertFalse(hold.denied)
        assertNotNull("the job really started (onStartJob)", waitFor(15_000) { if (hold.confirmed()) true else null })
        assertTrue(CodeLspKeepAwake.isRunning)
        onMain { hold.end() }
        assertNotNull("ending the last hold finishes the job", waitFor(5_000) { if (!CodeLspKeepAwake.isRunning && !pending()) true else null })
    }

    @Test fun holdWhoseJobNeverStartsIsNotConfirmedAndTheServiceStopsAtOnce() {
        // Accepted by the scheduler but never started (no expedited quota, a restricted bucket): never confirmed.
        val holder = CodeLspKeepAwake.holder(context) { true }
        val probe = onMain { holder.hold {} }
        Thread.sleep(500)
        assertFalse("scheduled is not held", probe.confirmed())
        onMain { probe.end() }
        // The service with that holder: not confirmed within its bound, so it stops now (on its injected clock).
        val fake = CodeLanguageServiceDeviceTest.MachineFake()
        var wall = 0L
        val machine = BuildMachine(UUID.fromString("6F1F3C1E-0000-4000-8000-000000000001"), "Test Mac", "127.0.0.1", 2222, "me")
        val service = onMain {
            CodeLanguageService(CodeProjectId.random(), "Demo", { action, input ->
                if (action == com.usesenko.app.code.core.CodeNative.LSP_SERVERS)
                    """[{"server":"pyright","displayName":"Pyright","languages":["python"],"found":[],"clients":[]}]""".toByteArray()
                else fake.call(action, input)
            }, CodeProjectSettingsStore(base), { listOf(machine) }, deviceId = { "device-test" }, now = { wall }, holder = holder,
                watchKeys = false, cardClock = { wall })
        }.also { services += it }
        runBlocking(Dispatchers.Main) { service.loadServers() }
        onMain { service.choose(machine.id, "python") }
        val card = onMain { service.startCard("python") }!!
        runBlocking(Dispatchers.Main) { card.open() }
        onMain {
            card.laidOut(card.version)
            card.commandVisibility(top = true, end = true, version = card.version)
        }
        wall += 1_001
        runBlocking(Dispatchers.Main) { card.start(card.version) }
        assertEquals(CodeServerStartCard.Phase.Started(7), onMain { card.phase })
        onMain { service.lifecycleChanged(foreground = false) }
        Thread.sleep(300)
        assertTrue("inside the bound: nothing yet", fake.stopped.isEmpty())
        wall += 2_100
        val stop = waitFor(3_000) { fake.stopped.firstOrNull() }
        assertNotNull("not held: stopped at once", stop)
        assertTrue("with the machine-side wait: $stop", stop!!.contains("\"waitMs\":3000"))
        assertEquals(CodeLanguageService.HostStop.BACKGROUND, onMain { service.client("pyright")?.hostStop })
    }
}
