package com.usesenko.app.wait

import com.usesenko.app.ui.chat.blocks.checklist.StringStore
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class WaitEngineTest {
    private class Mem : StringStore {
        var value: String? = null
        override fun read() = value
        override fun write(value: String) { this.value = value }
    }

    private var now = 1_000_000L
    private val store = WaitStore(Mem())
    private val armed = mutableListOf<Wait>()
    private val disarmed = mutableListOf<String>()
    private val failed = mutableListOf<Pair<String, String>>()
    private val checks = mutableListOf<String>()
    var checkResults = ArrayDeque<Pair<Int, String>>()

    /** What each resume sent (hidden note, visible text), or null when content() had nothing. */
    val sent = mutableListOf<Pair<String, String>?>()
    var result = WaitEngine.ResumeResult.STARTED
    var gate: CompletableDeferred<Unit>? = null
    var running = 0
    var maxRunning = 0

    private val engine = WaitEngine(
        store = store,
        clock = { now },
        check = { w -> checks += w.id; checkResults.removeFirstOrNull() ?: (1 to "") },
        resumer = { _, content ->
            running++; maxRunning = maxOf(maxRunning, running)
            try {
                gate?.await()
                val c = content()
                sent += c
                if (c == null) WaitEngine.ResumeResult.NOTHING_TO_SEND else result
            } finally { running-- }
        },
        arm = { armed += it },
        disarm = { disarmed += it },
        onFailed = { sid, note -> failed += sid to note },
    )

    private fun inWait(id: String, note: String, sid: String = "s1", at: Long = now) =
        Wait(id, sid, "in", note, now - 60, at, null, null, null).also { store.put(it) }

    private fun watch(id: String, note: String, sid: String = "s1") =
        Wait(id, sid, "watch", note, now - 600, now, now + 3600, 600, "check").also { store.put(it) }

    @Test fun severalDueWaitsInOneChatResumeTogether() = runTest {
        inWait("w_00000a", "first")
        inWait("w_00000b", "second")
        inWait("w_00000c", "other chat", sid = "s2")
        inWait("w_00000d", "later", at = now + 600)
        assertTrue(engine.fire("w_00000a"))
        assertEquals(1, sent.size)
        assertEquals("⏰ Wait finished: first\n⏰ Wait finished: second", sent[0]!!.second)
        assertTrue(sent[0]!!.first.contains("\"first\"") && sent[0]!!.first.contains("\"second\""))
        assertNull(store.get("w_00000a")); assertNull(store.get("w_00000b"))
        assertTrue("w_00000b" in disarmed)
        // The other chat and the not-yet-due wait are untouched.
        assertTrue(store.get("w_00000c") != null && store.get("w_00000d") != null)
        // The batched wait's own alarm later finds nothing to do.
        assertFalse(engine.fire("w_00000b"))
        assertEquals(1, sent.size)
        assertEquals(1, store.resumes("s1", now).size)
    }

    @Test fun watchChecksRunForEveryBatchedWaitAndAFailingOneStaysArmed() = runTest {
        inWait("w_00000a", "delay")
        watch("w_00000b", "pr passes")
        watch("w_00000c", "pr pending")
        checkResults = ArrayDeque(listOf(0 to "APPROVED", 1 to "PENDING"))
        engine.fire("w_00000a")
        assertEquals(listOf("w_00000b", "w_00000c"), checks)
        assertEquals("⏰ Wait finished: delay\n⏰ Wait finished: pr passes", sent.single()!!.second)
        val rearmed = store.get("w_00000c")!!
        assertEquals(now + 600, rearmed.nextAt)
        assertTrue(armed.any { it.id == "w_00000c" })
    }

    @Test fun neverTwoResumesAtOnceForOneChat() = runTest {
        gate = CompletableDeferred()
        inWait("w_00000a", "first")
        val one = async { engine.fire("w_00000a") }
        runCurrent()
        assertEquals(1, running)
        // A new wait becomes due and fires while the first resume is still waiting for the chat.
        inWait("w_00000b", "second")
        val two = async { engine.fire("w_00000b") }
        runCurrent(); yield()
        assertEquals(1, running)
        gate!!.complete(Unit)
        one.await(); two.await()
        assertEquals(1, maxRunning)
        assertEquals(2, sent.size)
    }

    @Test fun waitsCancelledWhileTheChatWasBusyAreLeftOut() = runTest {
        gate = CompletableDeferred()
        inWait("w_00000a", "kept")
        inWait("w_00000b", "cancelled")
        val one = async { engine.fire("w_00000a") }
        runCurrent()
        store.remove(listOf("w_00000b"))
        gate!!.complete(Unit)
        one.await()
        assertEquals("⏰ Wait finished: kept", sent.single()!!.second)
    }

    @Test fun nothingLeftToSendIsNotAResume() = runTest {
        gate = CompletableDeferred()
        inWait("w_00000a", "gone")
        val one = async { engine.fire("w_00000a") }
        runCurrent()
        store.remove(listOf("w_00000a"))
        gate!!.complete(Unit)
        assertFalse(one.await())
        assertNull(sent.single())
        assertTrue(store.resumes("s1", now).isEmpty())
        assertTrue(failed.isEmpty())
    }

    @Test fun aFailedResumeIsNotCountedTowardTheDailyLimit() = runTest {
        result = WaitEngine.ResumeResult.FAILED
        inWait("w_00000a", "note")
        assertFalse(engine.fire("w_00000a"))
        assertTrue(store.resumes("s1", now).isEmpty())
        assertEquals(listOf("s1" to "note"), failed)
        assertNull(store.get("w_00000a"))
    }

    @Test fun aBusyChatPutsTheWaitsBackForAMinute() = runTest {
        inWait("w_00000a", "note")
        val engineBusy = WaitEngine(
            store = store, clock = { now }, check = { 1 to "" },
            resumer = { _, _ -> WaitEngine.ResumeResult.BUSY },
            arm = { armed += it }, disarm = { disarmed += it }, onFailed = { s, n -> failed += s to n },
        )
        assertFalse(engineBusy.fire("w_00000a"))
        assertEquals(now + 60, store.get("w_00000a")!!.nextAt)
        assertTrue(armed.any { it.id == "w_00000a" && it.nextAt == now + 60 })
        assertTrue(store.resumes("s1", now).isEmpty())
        assertTrue(failed.isEmpty())
    }

    @Test fun aWaitThatIsNotDueYetIsRearmed() = runTest {
        inWait("w_00000a", "note", at = now + 30)
        assertFalse(engine.fire("w_00000a"))
        assertTrue(sent.isEmpty())
        assertEquals(listOf("w_00000a"), armed.map { it.id })
    }
}
