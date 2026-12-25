package com.usesenko.app.webhooks

import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.webhooks.push.PushSetup
import com.usesenko.app.webhooks.push.uploadIfNew
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class PushSetupTest {
    private val store = WebhookOpenedStore(MemoryPreferences())
    private val uploaded = mutableListOf<String>()
    private var account: String? = "one"
    private var succeeds = true

    private fun upload(token: String) = runBlocking {
        uploadIfNew(store, { account }, token) { uploaded += it; succeeds }
    }

    @Test fun pushIsOffWhenAnyValueIsBlank() {
        assertNull(PushSetup.config("p", "", "k", "s"))
        assertNull(PushSetup.config("", "a", "k", "s"))
        assertNull(PushSetup.config("p", "a", " ", "s"))
        assertNull(PushSetup.config("p", "a", "k", ""))
        assertNotNull(PushSetup.config("p", "a", "k", "s"))
    }

    @Test fun aTokenIsUploadedOnceForTheSameAccount() {
        upload("t1"); upload("t1")
        assertEquals(listOf("t1"), uploaded)
        assertEquals("t1", store.pushToken)
    }

    @Test fun aNewTokenIsUploadedAgain() {
        upload("t1"); upload("t2")
        assertEquals(listOf("t1", "t2"), uploaded)
    }

    @Test fun anotherAccountUploadsTheSameTokenAgain() {
        upload("t1"); account = "two"; upload("t1")
        assertEquals(listOf("t1", "t1"), uploaded)
    }

    @Test fun aFailedUploadIsTriedAgainAndTheTokenStaysForSignOut() {
        succeeds = false; upload("t1")
        assertEquals("t1", store.pushToken)
        succeeds = true; upload("t1")
        assertEquals(listOf("t1", "t1"), uploaded)
    }

    @Test fun withoutASessionNothingIsUploadedOrKept() {
        account = null; upload("t1")
        assertEquals(emptyList<String>(), uploaded)
        assertNull(store.pushToken)
    }

    @Test fun anAccountThatChangesMidUploadIsNotCached() {
        runBlocking { uploadIfNew(store, { account }, "t1") { account = "two"; true } }
        upload("t1")
        assertEquals(listOf("t1"), uploaded)
    }
}
