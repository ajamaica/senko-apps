package com.usesenko.app.wait

import com.usesenko.app.ui.chat.consumeChatTurn
import com.usesenko.app.ui.chat.parkChatTurn
import com.usesenko.app.ui.chat.PendingChatTurn
import com.usesenko.app.ui.chat.PastedText
import com.usesenko.app.ui.chat.deferredSendAccepted
import org.junit.Assert.*
import org.junit.Test

class DeferredWaitResumeTest {
    private val users = ComposerState("unfinished caption", listOf("photo"), listOf("checked milk"), "old-message", listOf(PastedText(0, "user's private paste")))

    @Test fun delayedCompactionResumeUsesTheWaitSnapshotAfterComposerRestoration() {
        val chat = object : ResumableChat<String> {
            override var composer = users
            override var pendingNote: String? = null
            lateinit var pending: PendingChatTurn<String>
            override fun send(text: String): Boolean {
                pending = parkChatTurn(text, this)
                return deferredSendAccepted(streaming = false, hasPendingTurn = true)
            }
        }
        val accepted = sendResume(chat, "hidden wait source", "Wait finished")
        assertEquals(users, chat.composer)
        assertNull(chat.pendingNote)
        // Both automatic compaction and a dialog resume happen after this restoration.
        val turn = consumeChatTurn("Wait finished", chat, chat.pending.resolve())
        assertEquals("Wait finished", turn.text)
        assertEquals("hidden wait source", turn.sourceNote)
        assertTrue(turn.composer.attachments.isEmpty())
        assertTrue(turn.composer.cardNotes.isEmpty())
        assertTrue(turn.composer.pastedTexts.isEmpty())
        assertNull("wait resume must never truncate an edited history tail", turn.composer.editingId)
        assertTrue("a parked turn is accepted even before streaming begins", accepted)
        assertEquals("consuming the parked wait must leave the user's live composer intact", users, chat.composer)
        assertNull(chat.pendingNote)
    }

    @Test fun aParkedUserEditKeepsItsOriginalAttachmentsPasteAndEditAnchor() {
        val pending = PendingChatTurn.capture("[Pasted#0]", users, "source")
        val nextComposer = users.copy(draft = "new draft", attachments = listOf("new-photo"), editingId = "different-message", pastedTexts = listOf(PastedText(0, "replacement paste")))
        val live = object : TurnComposer<String> {
            override var composer = nextComposer
            override var pendingNote: String? = "different source"
        }
        val resolved = consumeChatTurn("[Pasted#0]", live, pending.resolve())
        assertEquals(users, resolved.composer)
        assertEquals("source", resolved.sourceNote)
        assertEquals("[Pasted#0]", resolved.text)
        assertEquals(nextComposer, live.composer)
        assertEquals("different source", live.pendingNote)
    }

    @Test fun aSnapshotWithNoEditOrSourceDoesNotFallBackToLiveState() {
        val live = object : TurnComposer<String> {
            override var composer = users
            override var pendingNote: String? = "user's next source"
        }
        val empty = users.copy(attachments = emptyList(), editingId = null, cardNotes = emptyList(), pastedTexts = emptyList())
        val snapshot = PendingChatTurn.capture("resumed", empty, null).resolve()
        val consumed = consumeChatTurn("resumed", live, snapshot)
        assertNull(consumed.composer.editingId)
        assertNull(consumed.sourceNote)
        assertTrue(consumed.composer.attachments.isEmpty())
        assertEquals(users, live.composer)
        assertEquals("user's next source", live.pendingNote)
    }
}
