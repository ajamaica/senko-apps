package com.usesenko.app.offload

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NotificationActionsTest {
    private val archive = NotificationActions.Info("Archive", acceptsText = false)
    private val reply = NotificationActions.Info("Reply", acceptsText = true)

    @Test fun picksTheFirstActionThatTakesText() {
        assertEquals(1, NotificationActions.replyIndex(listOf(archive, reply), null))
    }

    @Test fun honorsARequestedReplyAction() {
        assertEquals(2, NotificationActions.replyIndex(listOf(reply, archive, reply), 2))
    }

    @Test fun refusesActionsThatCannotTakeText() {
        assertNull(NotificationActions.replyIndex(listOf(archive, reply), 0))
        assertNull(NotificationActions.replyIndex(listOf(archive), null))
        assertNull(NotificationActions.replyIndex(listOf(reply), 4))
        assertNull(NotificationActions.replyIndex(listOf(reply), -1))
    }
}
