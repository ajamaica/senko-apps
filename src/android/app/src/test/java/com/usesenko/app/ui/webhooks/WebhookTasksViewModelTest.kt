package com.usesenko.app.ui.webhooks

import com.usesenko.app.R
import com.usesenko.app.publish.PublishReply
import com.usesenko.app.testing.MemoryPreferences
import com.usesenko.app.ui.webhooks.WebhookTasksViewModel.Access
import com.usesenko.app.webhooks.WebhookBackend
import com.usesenko.app.webhooks.WebhookTask
import com.usesenko.app.webhooks.WebhookTaskStore
import com.usesenko.app.webhooks.WebhookTransport
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

class WebhookTasksViewModelTest {
    /** A scripted server: it keeps the webhooks it was given and can be made to refuse or hold a call. */
    private class Server : WebhookTransport {
        var subscriber = true
        var offline = false
        /** A refusal for the calls whose "METHOD path" starts with the key. */
        val refuse = mutableMapOf<String, PublishReply>()
        val hooks = linkedMapOf<String, JSONObject>()
        val calls = mutableListOf<String>()
        var events = JSONArray()
        var held: CompletableDeferred<Unit>? = null
        var heldPatch: CompletableDeferred<Unit>? = null
        private var urls = 0

        fun add(name: String, enabled: Boolean = true): String {
            val id = UUID.randomUUID().toString()
            hooks[id] = JSONObject().put("id", id).put("name", name).put("enabled", enabled)
                .put("created_at", "2026-12-24T10:00:00+00:00").put("last_event_at", JSONObject.NULL).put("event_count", 0)
            return id
        }

        override suspend fun call(method: String, path: String, fields: JSONObject?): PublishReply? {
            calls += "$method $path"
            held?.await()
            if (method == "PATCH") heldPatch?.await()
            if (offline) return null
            refuse.entries.firstOrNull { "$method $path".startsWith(it.key) }?.let { return it.value }
            val parts = path.removePrefix("/v1/webhooks").split('/').filter { it.isNotEmpty() }
            val id = parts.firstOrNull()
            if (id != null && id !in hooks) return refusal(404, "not_found")
            return when {
                method == "GET" && id == null -> ok(JSONObject().put("subscriber", subscriber).put("webhooks", JSONArray(hooks.values)))
                method == "GET" -> ok(JSONObject().put("events", events))
                method == "POST" && id == null -> ok(withUrl(add(fields!!.getString("name"))))
                method == "POST" -> ok(withUrl(id!!))
                method == "PATCH" -> {
                    fields!!.keys().forEach { hooks.getValue(id!!).put(it, fields.get(it)) }
                    ok(hooks.getValue(id!!))
                }
                else -> { hooks.remove(id); PublishReply(204, "") }
            }
        }

        private fun withUrl(id: String) = JSONObject(hooks.getValue(id).toString()).put("url", "https://example.test/hooks/${++urls}")
        private fun ok(body: JSONObject) = PublishReply(200, body.toString())
    }

    private val server = Server()
    private val store = WebhookTaskStore(MemoryPreferences())
    private var account: String? = "one"
    private val model = WebhookTasksViewModel(WebhookBackend(server), store) { account }

    /** A stored task whose webhook the server has. */
    private fun task(name: String = "Deploys", needsSync: Boolean = false): WebhookTask {
        val task = WebhookTask(name = name, prompt = "triage", webhookId = server.add(name), url = "https://example.test/hooks/0", needsSync = needsSync)
        store.upsert(task)
        return task
    }

    private fun only() = store.all().single()

    @Test fun aNewTaskIsStoredOnlyAfterTheServerCreatesIt() = runBlocking {
        val held = CompletableDeferred<Unit>().also { server.held = it }
        val saving = async(start = CoroutineStart.UNDISPATCHED) { model.save(null, " Deploys ", "triage", true) }
        assertTrue(model.busy.value)
        assertTrue(store.all().isEmpty())
        held.complete(Unit)
        val saved = saving.await()!!
        assertEquals(saved, only())
        assertEquals("Deploys", saved.name)
        assertEquals("https://example.test/hooks/1", saved.url)
        assertEquals(setOf(saved.webhookId), server.hooks.keys)
        assertEquals(saved.id, model.firstSave.value)
        assertEquals(false, model.busy.value)
    }

    @Test fun aNewTaskThatStartsOffIsTurnedOffOnTheServer() = runBlocking {
        val saved = model.save(null, "Deploys", "triage", false)!!
        assertEquals(false, server.hooks.getValue(saved.webhookId).getBoolean("enabled"))
        assertEquals(false, only().needsSync)
    }

    @Test fun onlyTheSaveThatMakesATaskRunnableKeepsTheEditorOpen() = runBlocking {
        val task = task()
        model.save(task, "Deploys", "summarise", true)
        assertNull(model.firstSave.value)
        store.update(task.id) { it.copy(prompt = "") }
        model.save(task, "Deploys", "summarise", true)
        assertEquals(task.id, model.firstSave.value)
        model.firstSaveHandled()
        assertNull(model.firstSave.value)
    }

    @Test fun aRefusedCreateStoresNothingAndExplains() = runBlocking {
        server.refuse["POST"] = refusal(409, "webhook_limit")
        assertNull(model.save(null, "Deploys", "triage", true))
        assertEquals(R.string.webhook_limit, model.message.value)
        server.refuse["POST"] = refusal(500, "oops")
        assertNull(model.save(null, "Deploys", "triage", true))
        assertEquals(R.string.webhook_change_failed, model.message.value)
        server.offline = true
        assertNull(model.save(null, "Deploys", "triage", true))
        assertEquals(R.string.webhook_offline, model.message.value)
        server.offline = false
        server.refuse["POST"] = refusal(402, "subscription_required")
        assertNull(model.save(null, "Deploys", "triage", true))
        assertEquals(R.string.webhook_needs_subscription, model.message.value)
        assertEquals(Access.NoSubscription, model.access.value)
        assertTrue(store.all().isEmpty())
        // Known not to subscribe: nothing more is asked for.
        server.calls.clear()
        assertNull(model.save(null, "Deploys", "triage", true))
        assertTrue(server.calls.isEmpty())
    }

    @Test fun anOfflineRenameIsKeptAndMarkedToSync() = runBlocking {
        val task = task()
        server.offline = true
        val saved = model.save(task, "Builds", "triage", false)!!
        assertEquals("Builds", saved.name)
        assertEquals(false, saved.enabled)
        assertTrue(only().needsSync)
        assertEquals(listOf(saved), model.tasks.value)
    }

    @Test fun savingUsesTheStoredTaskNotTheCopyOnScreen() = runBlocking {
        val stale = task()
        store.recordRun(stale.id, "session")
        store.update(stale.id) { it.copy(url = "https://example.test/hooks/new") }
        model.save(stale, "Deploys", "summarise", true)
        assertEquals("https://example.test/hooks/new", only().url)
        assertEquals("session", only().runs.single().sessionId)
        assertEquals("summarise", only().prompt)
        // Only the prompt changed, which stays on the phone.
        assertTrue(server.calls.isEmpty())
    }

    @Test fun refreshClearsTheMarkOnceTheServerAnswers() = runBlocking {
        val task = task(needsSync = true)
        server.offline = true
        model.refresh()
        assertTrue(only().needsSync)
        server.offline = false
        model.refresh()
        assertEquals(false, only().needsSync)
        assertEquals(task.name, server.hooks.getValue(task.webhookId).getString("name"))
        assertEquals(listOf(only()), model.tasks.value)
    }

    @Test fun aMissingWebhookIsNotClearedByTheRetry() = runBlocking {
        val task = task(needsSync = true)
        server.hooks.clear()
        model.refresh()
        assertEquals(task, only())
        assertTrue(task.webhookId in model.gone.value)
        assertTrue(server.calls.none { it.startsWith("POST") || it.startsWith("DELETE") })
    }

    @Test fun deletingOfflineKeepsTheTask() = runBlocking {
        val task = task()
        server.offline = true
        assertEquals(false, model.delete(task))
        assertEquals(task, only())
        assertEquals(R.string.webhook_offline, model.message.value)
        server.offline = false
        assertTrue(model.delete(task))
        assertTrue(store.all().isEmpty())
        assertTrue(server.hooks.isEmpty())
    }

    @Test fun aTaskWhoseWebhookIsAlreadyGoneCanBeDeleted() = runBlocking {
        val task = task()
        server.hooks.clear()
        assertTrue(model.delete(task))
        assertTrue(store.all().isEmpty())
    }

    @Test fun regeneratingReplacesOnlyTheUrl() = runBlocking {
        val task = task()
        store.recordRun(task.id, "session")
        val before = only()
        val after = model.regenerate(task)!!
        assertEquals(before.copy(url = "https://example.test/hooks/1", owner = "one"), after)
        assertEquals(after, only())
    }

    @Test fun regeneratingADeletedWebhookMakesANewOne() = runBlocking {
        val task = task()
        store.update(task.id) { it.copy(enabled = false) }
        server.hooks.clear()
        val after = model.regenerate(task)!!
        assertTrue(after.webhookId != task.webhookId)
        assertEquals(task.id, after.id)
        assertEquals(false, after.enabled)
        assertEquals(false, after.needsSync)
        assertEquals("Deploys", server.hooks.getValue(after.webhookId).getString("name"))
        assertEquals(false, server.hooks.getValue(after.webhookId).getBoolean("enabled"))
    }

    @Test fun orphansAreServerWebhooksNoTaskPointsTo() = runBlocking {
        task()
        val other = server.add("Elsewhere")
        model.refresh()
        assertEquals(listOf(other), model.orphans.value.map { it.id })
        assertTrue(model.deleteOrphan(model.orphans.value.single()))
        assertTrue(model.orphans.value.isEmpty())
        assertEquals(1, server.hooks.size)
    }

    @Test fun adoptingAnOrphanRegeneratesAndStoresATask() = runBlocking {
        val id = server.add("Elsewhere", enabled = false)
        model.refresh()
        val orphan = model.orphans.value.single()
        val adopted = model.adopt(orphan)!!
        assertEquals(adopted, only())
        assertEquals(listOf("Elsewhere", "", id), listOf(adopted.name, adopted.prompt, adopted.webhookId))
        assertEquals(false, adopted.enabled)
        assertEquals("https://example.test/hooks/1", adopted.url)
        assertTrue(model.orphans.value.isEmpty())
        // A second tap on the same row makes no second task and no second address.
        assertEquals(adopted, model.adopt(orphan))
        assertEquals(1, server.calls.count { it.endsWith("regenerate") })
    }

    @Test fun accessFollowsTheServer() = runBlocking {
        assertEquals(Access.Loading, model.access.value)
        model.refresh()
        assertEquals(Access.Subscriber, model.access.value)
        server.subscriber = false
        model.refresh()
        assertEquals(Access.NoSubscription, model.access.value)
        server.subscriber = true
        model.refresh()
        server.offline = true
        model.refresh()
        assertEquals(Access.Offline, model.access.value)
        assertTrue(model.readable.value)
        server.offline = false
        server.refuse["GET"] = refusal(429, "slow_down")
        model.refresh()
        assertEquals(Access.Unavailable, model.access.value)
        assertTrue(model.readable.value)
        server.refuse["GET"] = refusal(401, "sign_in_required")
        model.refresh()
        assertEquals(Access.NoSubscription, model.access.value)
    }

    @Test fun aFailedListNeverUpgradesSomeoneNotSubscribed() = runBlocking {
        task()
        server.subscriber = false
        model.refresh()
        server.offline = true
        model.refresh()
        assertEquals(Access.NoSubscription, model.access.value)
        server.offline = false
        server.refuse["GET"] = refusal(500, "oops")
        model.refresh()
        assertEquals(Access.NoSubscription, model.access.value)
        // Remembered for a cold start too.
        val restarted = WebhookTasksViewModel(WebhookBackend(server), store) { account }
        restarted.refresh()
        assertEquals(Access.NoSubscription, restarted.access.value)
        assertEquals(false, restarted.readable.value)
    }

    @Test fun aColdStartOfflineShowsNoAddressUntilTheServerHasSpoken() = runBlocking {
        task()
        server.offline = true
        model.refresh()
        assertEquals(Access.Offline, model.access.value)
        assertEquals(false, model.readable.value)
        server.offline = false
        model.refresh()
        server.offline = true
        val restarted = WebhookTasksViewModel(WebhookBackend(server), store) { account }
        restarted.refresh()
        assertEquals(Access.Offline, restarted.access.value)
        assertTrue(restarted.readable.value)
        // Another account's answer is not this one's.
        account = "two"
        restarted.refresh()
        assertEquals(false, restarted.readable.value)
    }

    @Test fun aSubscriptionRefusalOnRegenerateEndsTheSubscriberState() = runBlocking {
        val task = task()
        server.add("Elsewhere")
        model.refresh()
        server.refuse["POST"] = refusal(402, "subscription_required")
        assertNull(model.regenerate(task))
        assertLapsed()
    }

    @Test fun aSubscriptionRefusalOnAdoptEndsTheSubscriberState() = runBlocking {
        task()
        server.add("Elsewhere")
        model.refresh()
        server.refuse["POST"] = refusal(402, "subscription_required")
        assertNull(model.adopt(model.orphans.value.single()))
        assertLapsed()
    }

    private suspend fun assertLapsed() {
        assertEquals(R.string.webhook_needs_subscription, model.message.value)
        assertEquals(Access.NoSubscription, model.access.value)
        assertEquals(false, model.readable.value)
        assertTrue(model.orphans.value.isEmpty())
        server.offline = true
        model.refresh()
        assertEquals(Access.NoSubscription, model.access.value)
    }

    @Test fun leavingTheScreenDoesNotDropTheReply() = runBlocking {
        val held = CompletableDeferred<Unit>().also { server.held = it }
        val saving = launch(start = CoroutineStart.UNDISPATCHED) { model.save(null, "Deploys", "triage", true) }
        saving.cancel()
        held.complete(Unit)
        saving.join()
        assertEquals(setOf(only().webhookId), server.hooks.keys)
        assertEquals("triage", only().prompt)
        assertEquals(false, model.busy.value)
    }

    @Test fun aSessionThatEndsDuringTheListIsNotLeftLoading() = runBlocking {
        task()
        val held = CompletableDeferred<Unit>().also { server.held = it }
        val refreshing = async(start = CoroutineStart.UNDISPATCHED) { model.refresh() }
        account = null
        held.complete(Unit)
        refreshing.await()
        assertEquals(Access.NoSubscription, model.access.value)
    }

    @Test fun aRejectedSessionDropsTheOrphans() = runBlocking {
        server.add("Elsewhere")
        model.refresh()
        server.refuse["GET"] = refusal(401, "sign_in_required")
        model.refresh()
        assertTrue(model.orphans.value.isEmpty())
    }

    @Test fun anOlderChangeCannotLandAfterANewerOne() = runBlocking {
        val task = task(needsSync = true)
        model.refresh()
        store.update(task.id) { it.copy(needsSync = true) }
        val other = WebhookTasksViewModel(WebhookBackend(server), store) { account }
        val held = CompletableDeferred<Unit>().also { server.heldPatch = it }
        server.calls.clear()
        val older = launch(start = CoroutineStart.UNDISPATCHED) { model.refresh() }
        val newer = launch(start = CoroutineStart.UNDISPATCHED) { other.save(task, "Builds", "triage", true) }
        assertEquals(1, server.calls.count { it.startsWith("PATCH") })
        held.complete(Unit)
        older.join()
        newer.join()
        assertEquals("Builds", server.hooks.getValue(task.webhookId).getString("name"))
        assertEquals(false, only().needsSync)
    }

    @Test fun someoneNotSubscribedIsAskedForNothingElseAndCanStillDelete() = runBlocking {
        val task = task(needsSync = true)
        server.add("Elsewhere")
        server.subscriber = false
        model.refresh()
        assertTrue(model.orphans.value.isEmpty())
        assertEquals(listOf("GET /v1/webhooks"), server.calls)
        assertTrue(model.delete(task))
    }

    @Test fun signingOutAsksTheServerNothing() = runBlocking {
        task()
        server.add("Elsewhere")
        model.refresh()
        account = null
        server.calls.clear()
        model.refresh()
        assertEquals(Access.NoSubscription, model.access.value)
        assertTrue(model.orphans.value.isEmpty())
        assertTrue(server.calls.isEmpty())
    }

    @Test fun anotherAccountStartsFromLoadingAndDoesNotOwnTheAddress() = runBlocking {
        val task = task()
        model.refresh()
        assertTrue(task.webhookId !in model.gone.value)
        account = "two"
        server.hooks.clear()
        val held = CompletableDeferred<Unit>().also { server.held = it }
        val refreshing = async(start = CoroutineStart.UNDISPATCHED) { model.refresh() }
        assertEquals(Access.Loading, model.access.value)
        held.complete(Unit)
        refreshing.await()
        assertTrue(task.webhookId in model.gone.value)
    }

    @Test fun anotherSubscriberOfflineIsNotShownTheFirstAccountsAddress() = runBlocking {
        val task = model.save(null, "Deploys", "triage", true)!!
        assertEquals("one", only().owner)
        assertTrue(model.showsUrl(task, model.gone.value))
        account = "two"
        store.rememberSubscriber("two", true)
        server.offline = true
        val restarted = WebhookTasksViewModel(WebhookBackend(server), store) { account }
        restarted.refresh()
        assertTrue(restarted.readable.value)
        assertTrue(restarted.gone.value.isEmpty())
        assertEquals(false, restarted.showsUrl(only(), restarted.gone.value))
        assertEquals(true, restarted.foreign(only()))
    }

    @Test fun aSuccessfulListClaimsTheTasksItNames() = runBlocking {
        val task = task()
        assertEquals(false, model.showsUrl(task, model.gone.value))
        assertEquals(false, model.foreign(task))
        server.offline = true
        model.refresh()
        assertNull(only().owner)
        server.offline = false
        server.subscriber = false
        model.refresh()
        assertEquals("one", only().owner)
        assertTrue(model.showsUrl(only(), model.gone.value))
        assertEquals(listOf(only()), model.tasks.value)
        account = null
        assertEquals(false, model.showsUrl(only(), model.gone.value))
    }

    @Test fun regeneratingAndAdoptingSetTheOwner() = runBlocking {
        val task = task()
        assertEquals("one", model.regenerate(task)!!.owner)
        store.delete(task.id)
        server.hooks.clear()
        server.add("Elsewhere")
        model.refresh()
        assertEquals("one", model.adopt(model.orphans.value.single())!!.owner)
        server.hooks.clear()
        account = "two"
        model.refresh()
        assertEquals("two", model.regenerate(only())!!.owner)
    }

    @Test fun anotherAccountsTaskIsNeverSentButKeepsItsChangeForItsOwner() = runBlocking {
        val task = task()
        model.refresh()
        account = "two"
        server.offline = true
        model.refresh()
        server.offline = false
        server.calls.clear()
        model.save(only(), "Builds", "triage", true)
        assertTrue(server.calls.none { it.startsWith("PATCH") })
        assertTrue(model.foreign(only()))
        assertEquals(R.string.common_on, taskLine(only(), model.foreign(only())))
        // Signed in again under a new session, the list claims it and the change goes out.
        account = "again"
        model.refresh()
        assertEquals("Builds", server.hooks.getValue(task.webhookId).getString("name"))
        assertEquals(false, only().needsSync)
    }

    @Test fun aTaskWithoutAPromptSaysSoBeforeAnythingElse() {
        val task = WebhookTask(name = "n", prompt = " ", webhookId = "h", url = "u", needsSync = true)
        assertEquals(R.string.webhook_needs_prompt, taskLine(task, false))
        assertEquals(R.string.webhook_waiting_sync, taskLine(task.copy(prompt = "p"), false))
        assertEquals(R.string.common_off, taskLine(task.copy(prompt = "p", needsSync = false, enabled = false), false))
    }

    @Test fun aBuildThatCannotPushSaysSoInsteadOfBlamingTheSetting() {
        assertEquals(R.string.webhook_notifications_unavailable, notificationsLine(available = false, allowed = true))
        assertEquals(R.string.webhook_notifications_unavailable, notificationsLine(available = false, allowed = false))
        assertEquals(R.string.webhook_notifications_off, notificationsLine(available = true, allowed = false))
        assertNull(notificationsLine(available = true, allowed = true))
    }

    @Test fun eventsAreNewestFirstAndAFailedLoadCanBeRetried() = runBlocking {
        val task = task()
        fun row(at: String) = JSONObject().put("id", UUID.randomUUID().toString()).put("received_at", at)
            .put("content_type", "application/json").put("size", 2).put("truncated", false)
        server.events = JSONArray(listOf(row("2026-12-24T10:00:00+00:00"), row("2026-12-24T11:00:00+00:00")))
        server.offline = true
        model.loadEvents(task)
        assertTrue(model.eventsFailed.value)
        server.offline = false
        model.loadEvents(task)
        assertEquals(false, model.eventsFailed.value)
        val times = model.events.value.map { it.receivedAtMs }
        assertEquals(times.sortedDescending(), times)
        assertEquals(2, times.size)
        assertNotNull(model.events.value.first())
    }

    private companion object {
        fun refusal(status: Int, code: String) = PublishReply(status, """{"error":{"code":"$code"}}""")
    }
}
