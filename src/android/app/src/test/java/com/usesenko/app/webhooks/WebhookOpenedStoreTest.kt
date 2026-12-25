package com.usesenko.app.webhooks

import android.content.SharedPreferences
import com.usesenko.app.testing.MemoryPreferences
import org.junit.Assert.assertEquals
import org.junit.Test

class WebhookOpenedStoreTest {
    /** Counts the writes that reach the disk before returning. */
    private class Committing(private val inner: SharedPreferences) : SharedPreferences by inner {
        var commits = 0
        override fun edit(): SharedPreferences.Editor {
            val editor = inner.edit()
            return object : SharedPreferences.Editor by editor {
                override fun putString(key: String, value: String?) = apply { editor.putString(key, value) }
                override fun commit(): Boolean { commits++; return editor.commit() }
            }
        }
    }

    @Test fun aDeliveryIsOnDiskBeforeThePushIsDoneWith() {
        val prefs = Committing(MemoryPreferences())
        WebhookOpenedStore(prefs).delivered("event", "hook", 1L)
        assertEquals(1, prefs.commits)
        assertEquals(true, WebhookOpenedStore(prefs).claim("event", "hook", 2L))
    }

    @Test fun aClaimIsOnDiskBeforeAnythingRuns() {
        val prefs = Committing(MemoryPreferences())
        val store = WebhookOpenedStore(prefs)
        store.delivered("event", "hook", 1L)
        store.claim("event", "hook", 2L)
        assertEquals(2, prefs.commits)
    }

    @Test fun aLinkNamingAnotherWebhookDoesNotUseUpTheClaim() {
        val store = WebhookOpenedStore(MemoryPreferences())
        store.delivered("event", "hook", 1L)
        assertEquals(false, store.claim("event", "other", 2L))
        assertEquals(true, store.claim("event", "hook", 2L))
    }

    @Test fun anOpenedEventCannotBeClaimedAgain() {
        val store = WebhookOpenedStore(MemoryPreferences())
        store.delivered("event", "hook", 1L)
        store.opened("event", "session")
        assertEquals(false, store.claim("event", "hook", 2L))
    }
}
