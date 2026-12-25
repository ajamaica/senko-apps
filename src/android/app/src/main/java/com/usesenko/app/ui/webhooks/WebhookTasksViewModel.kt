package com.usesenko.app.ui.webhooks

import android.content.Context
import androidx.annotation.StringRes
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import com.usesenko.app.R
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.webhooks.RemoteWebhook
import com.usesenko.app.webhooks.WebhookBackend
import com.usesenko.app.webhooks.WebhookEvent
import com.usesenko.app.webhooks.WebhookResult
import com.usesenko.app.webhooks.WebhookResult.Why
import com.usesenko.app.webhooks.WebhookTask
import com.usesenko.app.webhooks.WebhookTaskStore
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

/**
 * The webhook tasks on this phone next to the webhooks the server has. The server must agree before a webhook is made,
 * replaced or removed; a new name and on or off are kept at once and sent again while a task needs it.
 * [account] names the signed-in session, null when there is none. Call from the main thread.
 */
internal class WebhookTasksViewModel(
    private val backend: WebhookBackend,
    private val store: WebhookTaskStore,
    private val account: () -> String? = { "" },
) : ViewModel() {
    sealed class Access {
        object Loading : Access()
        object Offline : Access()
        /** The server answered, but not with the list. */
        object Unavailable : Access()
        object NoSubscription : Access()
        object Subscriber : Access()
    }

    private val accessState = MutableStateFlow<Access>(Access.Loading)
    val access: StateFlow<Access> = accessState.asStateFlow()

    private val taskState = MutableStateFlow(store.all())
    val tasks: StateFlow<List<WebhookTask>> = taskState.asStateFlow()

    private val readableState = MutableStateFlow(false)
    /** Whether the server has said this account subscribes; without that no address is shown. */
    val readable: StateFlow<Boolean> = readableState.asStateFlow()

    private val orphanState = MutableStateFlow<List<RemoteWebhook>>(emptyList())
    val orphans: StateFlow<List<RemoteWebhook>> = orphanState.asStateFlow()

    private val goneState = MutableStateFlow<Set<String>>(emptySet())
    /** Webhook ids of tasks here that the signed-in account does not have: their address is not shown. */
    val gone: StateFlow<Set<String>> = goneState.asStateFlow()

    private val eventState = MutableStateFlow<List<WebhookEvent>>(emptyList())
    /** Newest first, for the webhook last asked about. */
    val events: StateFlow<List<WebhookEvent>> = eventState.asStateFlow()

    private val eventsFailedState = MutableStateFlow(false)
    val eventsFailed: StateFlow<Boolean> = eventsFailedState.asStateFlow()

    private val messageState = MutableStateFlow<Int?>(null)
    val message: StateFlow<Int?> = messageState.asStateFlow()

    private val busyState = MutableStateFlow(false)
    /** A change is on its way to the server; another is not started until it lands. */
    val busy: StateFlow<Boolean> = busyState.asStateFlow()

    private val firstSaveState = MutableStateFlow<String?>(null)
    /** The id of a task that just became runnable: the editor stays open and asks for notifications. */
    val firstSave: StateFlow<String?> = firstSaveState.asStateFlow()

    private var shownFor: String? = null
    private var eventsOf: String? = null
    private var changingFor: String? = null
    private val removed = mutableSetOf<String>()

    fun firstSaveHandled() { firstSaveState.value = null }

    /** Whether [task] is known to belong to some other session than this one. */
    fun foreign(task: WebhookTask): Boolean = task.owner != null && task.owner != account()

    /** The address is all it takes to post, so it shows only to the session the server said holds it. */
    fun showsUrl(task: WebhookTask, gone: Set<String>): Boolean =
        task.owner != null && !foreign(task) && task.webhookId !in gone

    /** Follows the stored tasks, so a change that lands after its screen was left still shows. */
    suspend fun watch() = store.observe().collect { taskState.value = it }

    /** Asks the server who this is and what it has, then sends the changes still waiting. */
    suspend fun refresh() {
        val owner = account()
        if (owner != shownFor) forget()
        shownFor = owner
        messageState.value = null
        reload()
        if (owner == null) {
            accessState.value = Access.NoSubscription
            return
        }
        readableState.value = store.subscriber(owner) == true
        val asked = store.all().map { it.webhookId }
        val result = backend.list()
        // Signed out or in as someone else while the call was out: the reply is not theirs.
        if (account() != owner) return refresh()
        when (result) {
            is WebhookResult.Refused -> when (result.why) {
                Why.SIGNED_OUT, Why.SUBSCRIPTION -> noSubscription(owner)
                // No reply never upgrades what was last heard.
                else -> accessState.value = when {
                    store.subscriber(owner) == false -> Access.NoSubscription
                    result.why == Why.OFFLINE -> Access.Offline
                    else -> Access.Unavailable
                }
            }
            is WebhookResult.Ok -> {
                val (subscriber, remote) = result.value
                val ids = remote.map { it.id }.toSet()
                claim(owner, ids)
                reload()
                val here = store.all().map { it.webhookId }.toSet()
                goneState.value = asked.filterNot { it in ids }.toSet()
                if (!subscriber) return noSubscription(owner)
                remember(owner, true)
                orphanState.value = remote.filterNot { it.id in here || it.id in removed }
                accessState.value = Access.Subscriber
                sync()
            }
        }
    }

    /** Null when nothing was saved; [message] then says why. */
    suspend fun save(existing: WebhookTask?, name: String, prompt: String, enabled: Boolean): WebhookTask? = change {
        if (access.value == Access.NoSubscription) return@change refused(Why.SUBSCRIPTION)
        val title = name.trim().take(MAX_NAME)
        if (existing == null) make(title, prompt, enabled) else edit(existing.id, title, prompt, enabled)
    }

    /** A new address for [task]; a webhook deleted elsewhere is made again under the same name. */
    suspend fun regenerate(task: WebhookTask): WebhookTask? = change {
        val current = store.get(task.id) ?: return@change null
        when (val result = backend.regenerate(current.webhookId)) {
            is WebhookResult.Ok -> {
                val url = result.value.url ?: return@change refused(Why.SERVER)
                confirmed()
                store.update(current.id) { it.copy(url = url, owner = changingFor) }.also { reload() }
            }
            is WebhookResult.Refused ->
                if (result.why == Why.NOT_FOUND) remake(current.id) else refused(result.why)
        }
    }

    suspend fun delete(task: WebhookTask): Boolean = change {
        val current = store.get(task.id) ?: return@change true
        if (!remove(current.webhookId)) return@change false
        store.delete(current.id)
        reload()
        true
    } ?: false

    suspend fun deleteOrphan(webhook: RemoteWebhook): Boolean = change {
        remove(webhook.id).also { if (it) drop(webhook.id) }
    } ?: false

    /** Takes over a webhook made elsewhere. It gets a new address, since the server never tells the old one. */
    suspend fun adopt(webhook: RemoteWebhook): WebhookTask? = change {
        store.byWebhook(webhook.id)?.let { return@change it }
        when (val result = backend.regenerate(webhook.id)) {
            is WebhookResult.Ok -> {
                val url = result.value.url ?: return@change refused(Why.SERVER)
                confirmed()
                val task = WebhookTask(
                    name = webhook.name, prompt = "", enabled = webhook.enabled, webhookId = webhook.id, url = url,
                    owner = changingFor,
                )
                store.upsert(task)
                reload()
                orphanState.value = orphans.value.filterNot { it.id == webhook.id }
                task
            }
            is WebhookResult.Refused -> {
                if (result.why == Why.NOT_FOUND) drop(webhook.id)
                refused(result.why)
            }
        }
    }

    suspend fun loadEvents(task: WebhookTask) {
        if (eventsOf != task.webhookId) eventState.value = emptyList()
        eventsOf = task.webhookId
        eventsFailedState.value = false
        val owner = account()
        val result = backend.events(task.webhookId)
        if (account() != owner || eventsOf != task.webhookId) return
        when (result) {
            is WebhookResult.Ok -> eventState.value = result.value.sortedByDescending { it.receivedAtMs }
            is WebhookResult.Refused ->
                if (result.why == Why.NOT_FOUND) eventState.value = emptyList() else eventsFailedState.value = true
        }
    }

    private suspend fun make(name: String, prompt: String, enabled: Boolean): WebhookTask? {
        messageState.value = null
        val webhook = create(name) ?: return null
        val url = webhook.url ?: return refused(Why.SERVER)
        val task = WebhookTask(name = name, prompt = prompt, enabled = enabled, webhookId = webhook.id, url = url,
            needsSync = !enabled, owner = changingFor)
        store.upsert(task)
        reload()
        if (!enabled) push(task.id)
        firstSaveState.value = task.id
        return store.get(task.id)
    }

    private suspend fun edit(id: String, name: String, prompt: String, enabled: Boolean): WebhookTask? {
        messageState.value = null
        var first = false
        val saved = store.update(id) {
            first = it.prompt.isBlank() && prompt.isNotBlank()
            it.copy(
                name = name, prompt = prompt, enabled = enabled,
                needsSync = it.needsSync || it.name != name || it.enabled != enabled,
            )
        } ?: return null
        reload()
        if (saved.needsSync) push(id)
        if (first) firstSaveState.value = id
        return store.get(id)
    }

    private suspend fun remake(id: String): WebhookTask? {
        val name = store.get(id)?.name ?: return null
        val webhook = create(name) ?: return null
        val url = webhook.url ?: return refused(Why.SERVER)
        // The server's new webhook is on and has this name; anything else still has to be sent.
        val saved = store.update(id) {
            it.copy(webhookId = webhook.id, url = url, owner = changingFor, needsSync = !it.enabled || it.name != name)
        }
        reload()
        if (saved?.needsSync == true) push(id)
        return store.get(id)
    }

    private suspend fun create(name: String): RemoteWebhook? = when (val result = backend.create(name)) {
        is WebhookResult.Ok -> result.value.also { confirmed() }
        is WebhookResult.Refused -> refused(result.why)
    }

    private fun claim(owner: String, webhooks: Set<String>) {
        store.all().filter { it.webhookId in webhooks && it.owner != owner }
            .forEach { task -> store.update(task.id) { it.copy(owner = owner) } }
    }

    private suspend fun sync() {
        store.all().filter { it.needsSync }.forEach { push(it.id) }
    }

    /** Sends the stored name and on or off. The mark stays when they changed while the call was out. */
    private suspend fun push(id: String) = pushing.withLock {
        // Held until the reply is in, so an older PATCH cannot land after a newer one.
        withContext(NonCancellable) {
            val sent = store.get(id) ?: return@withContext
            // Another account's webhook is not this session's to change; the mark waits for its owner.
            if (foreign(sent)) return@withContext
            if (backend.update(sent.webhookId, sent.name, sent.enabled) !is WebhookResult.Ok) return@withContext
            store.update(id) {
                val same = it.webhookId == sent.webhookId && it.name == sent.name && it.enabled == sent.enabled
                if (same) it.copy(needsSync = false) else it
            }
            reload()
        }
    }

    /** True once the server no longer has the webhook. */
    private suspend fun remove(webhookId: String): Boolean {
        messageState.value = null
        val result = backend.delete(webhookId)
        if (result is WebhookResult.Refused && result.why != Why.NOT_FOUND) {
            refused(result.why)
            return false
        }
        removed += webhookId
        return true
    }

    private fun drop(webhookId: String) {
        removed += webhookId
        orphanState.value = orphans.value.filterNot { it.id == webhookId }
    }

    private suspend fun <T> change(work: suspend () -> T?): T? {
        if (busyState.value) return null
        busyState.value = true
        changingFor = account()
        return try {
            // Leaving the screen must not drop a reply: the server may already have acted.
            withContext(NonCancellable) { work() }
        } finally {
            busyState.value = false
        }
    }

    private fun refused(why: Why): Nothing? {
        val owner = changingFor
        if (why == Why.SUBSCRIPTION && owner != null && account() == owner) noSubscription(owner)
        messageState.value = explain(why)
        return null
    }

    @StringRes private fun explain(why: Why): Int = when (why) {
        Why.SUBSCRIPTION -> R.string.webhook_needs_subscription
        Why.LIMIT -> R.string.webhook_limit
        Why.OFFLINE, Why.SIGNED_OUT -> R.string.webhook_offline
        Why.NOT_FOUND, Why.EVENT_GONE, Why.SERVER -> R.string.webhook_change_failed
    }

    private fun reload() { taskState.value = store.all() }

    private fun remember(owner: String, subscriber: Boolean) {
        store.rememberSubscriber(owner, subscriber)
        readableState.value = subscriber
    }

    private fun noSubscription(owner: String) {
        remember(owner, false)
        orphanState.value = emptyList()
        accessState.value = Access.NoSubscription
    }

    /** The server only makes an address for a subscriber. */
    private fun confirmed() {
        val owner = changingFor
        if (owner != null && account() == owner) remember(owner, true)
    }

    /** Drops what belonged to the session shown before. */
    private fun forget() {
        accessState.value = Access.Loading
        readableState.value = false
        orphanState.value = emptyList()
        goneState.value = emptySet()
        eventState.value = emptyList()
        eventsFailedState.value = false
        messageState.value = null
        removed.clear()
    }

    companion object {
        /** The server's limit on a webhook's name. */
        const val MAX_NAME = 80

        /** Shared, since the list and the editor each have a view model. */
        private val pushing = Mutex()

        fun factory(context: Context): ViewModelProvider.Factory {
            val app = context.applicationContext
            return object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T {
                    val api = SenkoApiClient.get(app)
                    return WebhookTasksViewModel(WebhookBackend.live(app), WebhookTaskStore(app)) { api.accountKey } as T
                }
            }
        }
    }
}
