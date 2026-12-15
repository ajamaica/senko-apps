package com.usesenko.app.code.run

import android.os.Bundle
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.code.core.CodeNative
import com.usesenko.app.code.git.CodeCredentialProvider
import java.util.Collections
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The engine's SSH actions against the loopback build machine ([CodeSshTestServer]), with the device key in the real
 * Keystore: the first connection stops at the host key before the seed is ever asked for; after Trust, SE_SSH_TEST's job
 * asks the credential provider **on the engine's own job thread**, which code_jni.c attaches to the JVM
 * (`AttachCurrentThreadAsDaemon`) and detaches after: the path no earlier task had run on a device. The provider decrypts
 * the seed there, the shim copies and zeroes it, and the machine accepts the key. iOS twin: the UI tests' Trust → Connected.
 */
@RunWith(AndroidJUnit4::class)
class BuildMachineEngineDeviceTest {
    private val server = CodeSshTestServer(InstrumentationRegistry.getInstrumentation().targetContext)

    @After fun tearDown() = server.close()

    private class Ask(val thread: String, val threadId: Long, val isCaller: Boolean, val returned: ByteArray?)

    @Test fun testConnectsWithTheDeviceKeyThroughAnEngineJob() {
        server.require("A")
        val asks = Collections.synchronizedList(mutableListOf<Ask>())
        val real = CodeCredentialProvider(deviceKey = { server.key }) { null }
        val caller = Thread.currentThread()
        server.configure(provider = CodeNative.CredentialProvider { kind, request ->
            val answer = real.credential(kind, request)
            val thread = Thread.currentThread()
            // A thread the JVM started has a group and a known name; one a native thread attached is named "Thread-N" by the VM.
            asks += Ask(thread.name, thread.id, thread === caller, answer)
            answer
        })
        val engine = CodeBuildMachineEngine({ true })
        val machine = server.machine()

        val first = runBlocking { engine.test(machine) }
        val unknown = first as? BuildMachineCheck.HostKeyUnknown ?: throw AssertionError("first connect: $first")
        assertEquals(server.fingerprintA, unknown.key.fingerprint)
        assertEquals("127.0.0.1", unknown.key.host)
        assertEquals(server.port, unknown.key.port)
        assertTrue("the seed is never asked for before the host key passes", asks.isEmpty())

        runBlocking { engine.trust(unknown.key) }
        val second = runBlocking { engine.test(machine) }
        val connected = second as? BuildMachineCheck.Connected ?: throw AssertionError("after trust: $second")
        assertTrue(connected.uname, connected.uname.startsWith("Darwin"))
        assertTrue(connected.workFolder, connected.workFolder.startsWith("/") && connected.workFolder.endsWith("/senko-builds"))
        assertEquals("asked once, for this job", 1, asks.size)
        val ask = asks.single()
        assertFalse("asked on the engine's job thread, not the caller's", ask.isCaller)
        assertFalse("not a coroutine worker either: ${ask.thread}", ask.thread.startsWith("DefaultDispatcher"))
        assertNotEquals(caller.id, ask.threadId)
        assertTrue("the shim zeroed the array it was given", ask.returned!!.all { it == 0.toByte() })
        val line = "T7b job-thread ask: thread=\"${ask.thread}\" id=${ask.threadId}; result: Connected, uname=\"${connected.uname}\", " +
            "workFolder=\"${connected.workFolder}\""
        Log.i("T7b", line)
        InstrumentationRegistry.getInstrumentation().sendStatus(0, Bundle().apply { putString("stream", "$line\n") })

        // Again: the job thread attaches afresh (it was detached at the end of the last ask) and the key still works.
        val third = runBlocking { engine.test(machine) }
        assertTrue("$third", third is BuildMachineCheck.Connected)
        assertEquals(2, asks.size)
        runBlocking { engine.forget("127.0.0.1", server.port!!) }
    }

    @Test fun testAnotherKeyIsAuth() {
        server.require("A")
        server.configure(seed = null)
        val engine = CodeBuildMachineEngine({ true })
        val machine = server.machine()
        val unknown = runBlocking { engine.test(machine) } as BuildMachineCheck.HostKeyUnknown
        runBlocking { engine.trust(unknown.key) }
        assertEquals("a key the machine doesn't list is refused", BuildMachineCheck.Failed(BuildMachineProblem.AUTH),
            runBlocking { engine.test(machine) })
    }

    @Test fun testChangedHostKeyBlocksBeforeTheSeed() {
        server.require("B")
        var asked = 0
        val real = CodeCredentialProvider(deviceKey = { server.key }) { null }
        server.configure(provider = CodeNative.CredentialProvider { kind, request -> asked += 1; real.credential(kind, request) })
        val engine = CodeBuildMachineEngine({ true })
        runBlocking { engine.trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintA!!)) }
        val check = runBlocking { engine.test(server.machine()) }
        assertEquals(BuildMachineCheck.HostKeyChanged("127.0.0.1", server.port!!, server.fingerprintA!!, server.fingerprintB!!), check)
        assertEquals("the seed is never asked for a changed key", 0, asked)
        try {
            runBlocking { engine.trust(BuildMachineHostKey("127.0.0.1", server.port!!, server.fingerprintB!!)) }
            throw AssertionError("a pin is never replaced by Trust")
        } catch (refused: CodeNative.BridgeException) {
            assertEquals("hostKeyChanged", refused.code)
        }
    }
}
