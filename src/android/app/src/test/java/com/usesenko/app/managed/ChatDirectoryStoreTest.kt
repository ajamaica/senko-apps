package com.usesenko.app.managed

import com.usesenko.app.managed.SenkoApiClient.ChatConnection
import com.usesenko.app.managed.SenkoApiClient.ChatDirectory
import com.usesenko.app.ui.settings.integrationIconResource
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatDirectoryStoreTest {
    private val scope = CoroutineScope(Dispatchers.Unconfined)
    private fun gmail(status: String) = ChatDirectory(listOf(ChatConnection("gmail", status, "Gmail", "Inbox")), 0, 1)

    @Test fun `a failed refresh keeps the list and a new account starts empty`() {
        var fail = false
        val store = ChatDirectoryStore({ if (fail) error("offline") else gmail("connected") }, { _, _ -> null as String? }, scope)
        assertNull(store.state.value.directory)
        store.refresh()
        assertEquals(gmail("connected"), store.state.value.directory)
        fail = true
        store.refresh()
        assertEquals(gmail("connected"), store.state.value.directory)
        assertTrue(store.state.value.failed)
        assertFalse(store.state.value.refreshing)
        store.reset()
        assertNull(store.state.value.directory)
        assertFalse(store.state.value.failed)
    }

    @Test fun `an answer for a previous account is dropped`() {
        val answer = CompletableDeferred<ChatDirectory>()
        val store = ChatDirectoryStore({ answer.await() }, { _, _ -> null as String? }, scope)
        store.refresh()
        assertTrue(store.state.value.refreshing)
        store.reset()
        answer.complete(gmail("connected"))
        assertNull(store.state.value.directory)
    }

    @Test fun `connect shows pending and cancel returns to available`() = runBlocking {
        val page = "https://connect.composio.dev/link/test"
        val store = ChatDirectoryStore({ gmail("available") }, { _, connect -> page.takeIf { connect } }, scope)
        store.refresh()
        assertEquals(page, store.update(gmail("available").services[0]))
        val pending = store.state.value
        assertEquals("pending", pending.directory!!.services[0].status)
        assertEquals(1, pending.directory!!.used)
        assertNull(pending.working)
        assertNull(store.update(pending.directory!!.services[0]))
        assertEquals(gmail("available"), store.state.value.directory)
    }

    @Test fun `new apps have an icon`() {
        for (id in listOf("basecamp", "confluence", "jira", "quickbooks", "salesforce", "supabase", "trello", "zendesk",
            "zoho", "zoho_desk", "zoho_sign")) assertNotNull(id, integrationIconResource(id))
    }
}
