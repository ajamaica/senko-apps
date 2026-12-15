package com.usesenko.app.wait

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WaitResumeTest {
    /** Mimics ChatViewModel.sendMessage: consumes attachments, card notes, edit id and the note. */
    private class FakeChat(var composer0: ComposerState<String>, val startsTurn: Boolean = true, val wipesDraft: Boolean = false) :
        ResumableChat<String> {
        override var composer: ComposerState<String> = composer0
        override var pendingNote: String? = null
        var seen: Triple<ComposerState<String>, String?, String>? = null
        override fun send(text: String): Boolean {
            seen = Triple(composer, pendingNote, text)
            if (startsTurn) pendingNote = null // a started turn consumes the note
            composer = composer.copy(
                draft = if (wipesDraft) "" else composer.draft,
                attachments = emptyList(), cardNotes = emptyList(), editingId = null,
            )
            return startsTurn
        }
    }

    private val users = ComposerState(
        draft = "half-typed caption", attachments = listOf("photo.jpg"),
        cardNotes = listOf("[ticked: milk]"), editingId = "m_earlier",
    )

    @Test fun theResumeSendsOnlyItsOwnTextAndNote() {
        val chat = FakeChat(users)
        assertTrue(sendResume(chat, note = "<system-reminder>x</system-reminder>", text = "⏰ Wait finished: x"))
        val (atSend, note, text) = chat.seen!!
        assertEquals("⏰ Wait finished: x", text)
        assertEquals("<system-reminder>x</system-reminder>", note)
        assertEquals(emptyList<String>(), atSend.attachments)
        assertEquals(emptyList<String>(), atSend.cardNotes)
        assertNull("an edit in progress would truncate the chat", atSend.editingId)
    }

    @Test fun theUsersComposerIsPutBack() {
        val chat = FakeChat(users, wipesDraft = true)
        sendResume(chat, note = "n", text = "t")
        assertEquals(users, chat.composer)
    }

    @Test fun anUnconsumedNoteNeverRidesOnTheUsersNextMessage() {
        val chat = FakeChat(users, startsTurn = false)
        assertFalse(sendResume(chat, note = "n", text = "t"))
        assertNull(chat.pendingNote)
        assertEquals(users, chat.composer)
    }

    @Test fun aStaleServiceStopNeverStopsALaterFire() {
        val lease = ServiceLease(minRunMs = 2_000)
        lease.acquire(nowMs = 0)
        val stopA = lease.release(nowMs = 500)
        assertEquals(1_500L, stopA.delayMs)
        // Fire B starts the service just before A's delayed stop runs.
        lease.acquire(nowMs = 1_990)
        assertFalse(lease.mayStop(stopA))
        val stopB = lease.release(nowMs = 5_000)
        assertEquals(0L, stopB.delayMs)
        assertTrue(lease.mayStop(stopB))
    }

    @Test fun theServiceStaysWhileAnotherFireIsStillRunning() {
        val lease = ServiceLease(minRunMs = 2_000)
        lease.acquire(nowMs = 0)
        lease.acquire(nowMs = 10)
        val stopA = lease.release(nowMs = 3_000)
        assertFalse(lease.mayStop(stopA))
        assertTrue(lease.mayStop(lease.release(nowMs = 4_000)))
    }
}
