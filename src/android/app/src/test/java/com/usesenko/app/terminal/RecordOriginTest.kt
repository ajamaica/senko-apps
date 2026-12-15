package com.usesenko.app.terminal

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A record travels with what it is: the chat whose run printed it, and the mark that it came from
 * a record. Nothing is looked up again by address, so neither is lost when other records follow.
 */
class RecordOriginTest {
    @Test fun thePendingRecordCarriesItsChat() {
        SenkoOpenUrlBroker.webLimiter = RecordWebOpen.Limiter()
        SenkoOpenUrlBroker.consume()
        SenkoOpenUrlBroker.offer("senko://workspace/made-up.html", "chat-a")
        assertEquals(SenkoOpenUrlBroker.Record("senko://workspace/made-up.html", "chat-a"), SenkoOpenUrlBroker.pendingRecord.value)
        // Many more records later, the one taken is still marked as it was.
        val taken = SenkoOpenUrlBroker.pendingRecord.value
        repeat(100) { SenkoOpenUrlBroker.offer("https://made-up.example/$it", "chat-b") }
        assertEquals("chat-a", taken?.sessionId)
        SenkoOpenUrlBroker.consume()
        assertNull(SenkoOpenUrlBroker.pendingRecord.value)
        SenkoOpenUrlBroker.webLimiter = RecordWebOpen.Limiter()
        SenkoOpenUrlBroker.offer("https://made-up.example/terminal")
        assertNull(SenkoOpenUrlBroker.pendingRecord.value?.sessionId)
        SenkoOpenUrlBroker.consume()
    }

    @Test fun aRefusedRecordLeavesNothingPending() {
        SenkoOpenUrlBroker.consume()
        SenkoOpenUrlBroker.offer("https://x.example ", "chat-a")
        assertNull(SenkoOpenUrlBroker.pendingRecord.value)
    }

    @Test fun aFileRecordOpensOnlyInTheChatThatPrintedIt() {
        assertTrue(SenkoOpenRecord.opensHere(recordChat = "chat-a", onScreen = "chat-a"))
        assertFalse(SenkoOpenRecord.opensHere(recordChat = "chat-b", onScreen = "chat-a"))
        // From the terminal or the debug runner, or a chat not yet saved: no chat to match.
        assertFalse(SenkoOpenRecord.opensHere(recordChat = null, onScreen = "chat-a"))
        assertFalse(SenkoOpenRecord.opensHere(recordChat = "chat-a", onScreen = null))
    }
}
