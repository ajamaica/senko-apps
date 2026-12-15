package com.usesenko.app.notification

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ChannelRefreshTest {
    @Test fun `missing channel is created`() {
        assertTrue(NotificationChannels.needsUpdate(exists = false, "n", "d", "n", "d"))
    }

    @Test fun `existing channel with same text is left alone`() {
        assertFalse(NotificationChannels.needsUpdate(exists = true, "Agent Status", "d", "Agent Status", "d"))
    }

    @Test fun `existing channel with stale name is refreshed after a language change`() {
        assertTrue(NotificationChannels.needsUpdate(exists = true, "Agent Status", "d", "Estado del agente", "d"))
    }

    @Test fun `existing channel with stale description is refreshed`() {
        assertTrue(NotificationChannels.needsUpdate(exists = true, "n", "old", "n", "new"))
        assertTrue(NotificationChannels.needsUpdate(exists = true, "n", null, "n", "new"))
    }

    @Test fun `every shipped channel id is registered once`() {
        val ids = NotificationChannels.all.map { it.id }
        assertTrue(ids.size == ids.toSet().size)
        assertTrue("senko_alarms" in ids && "senko_scheduled_tasks" in ids && "senko_agent_notifications" in ids)
    }
}
