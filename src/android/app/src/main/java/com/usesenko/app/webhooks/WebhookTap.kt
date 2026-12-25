package com.usesenko.app.webhooks

import android.content.Context
import android.net.Uri
import com.usesenko.app.SenkoApp
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.suggestions.SessionSource
import com.usesenko.app.ui.chat.InputAttachment
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap

/** Where starting an event leads. */
sealed class WebhookRoute {
    data class Session(val sessionId: String) : WebhookRoute()

    /** A chat route that sends on arrival. */
    data class Draft(val route: String) : WebhookRoute()
    data class Notice(val kind: WebhookNotices.Kind) : WebhookRoute()
    object Ignore : WebhookRoute()
}

/** The event a draft was made from, written down when the turn carrying it is sent. [note] is that turn's. */
data class WebhookOrigin(val eventId: String, val taskId: String?, val note: String?) {
    /** False, writing nothing, for a turn whose note is not the draft's: that is some other message. */
    fun recordIfSent(sentNote: String?, opened: WebhookOpenedStore, tasks: WebhookTaskStore, sessionId: String): Boolean {
        if (sentNote != note) return false
        opened.opened(eventId, sessionId)
        taskId?.let { tasks.recordRun(it, sessionId) }
        return true
    }
}

/** Starts a webhook event: from its notification's link, or from the app's own event list. */
object WebhookTap {
    enum class Step { OPEN_EXISTING, RUN, NEEDS_PROMPT, TURNED_OFF, IGNORE }

    private const val KEEP_MS = 7 * 24 * 60 * 60 * 1000L

    /** Events being fetched now, so a second tap cannot make a second chat. */
    private val inFlight = ConcurrentHashMap.newKeySet<String>()

    fun step(task: WebhookTask?, openedSession: String?, claimed: Boolean, trusted: Boolean): Step = when {
        openedSession != null -> Step.OPEN_EXISTING
        !trusted && !claimed -> Step.IGNORE
        // With no instructions the message would be nothing but outside data.
        task == null || task.prompt.isBlank() -> Step.NEEDS_PROMPT
        !task.enabled -> Step.TURNED_OFF
        else -> Step.RUN
    }

    /**
     * [trusted] is true only for starts from the app's own event list. Any app can send the link, so
     * without it the event must have arrived by push, and it starts once.
     */
    suspend fun resolve(context: Context, webhookId: String, eventId: String, trusted: Boolean): WebhookRoute =
        withContext(Dispatchers.IO) {
            val app = context.applicationContext
            val backend = WebhookBackend.live(app)
            val ports = Ports(
                tasks = WebhookTaskStore(app),
                opened = WebhookOpenedStore(app),
                now = System::currentTimeMillis,
                signedIn = { SenkoApiClient.get(app).accountKey != null },
                sessionExists = { sessionExists(app, it) },
                fetch = backend::event,
                draft = { task, id, body -> draft(app, task, id, body) },
            )
            resolve(ports, webhookId, eventId, trusted)
        }

    /** What [resolve] needs from the phone and the server. */
    internal class Ports(
        val tasks: WebhookTaskStore,
        val opened: WebhookOpenedStore,
        val now: () -> Long,
        val signedIn: () -> Boolean,
        val sessionExists: suspend (String) -> Boolean,
        val fetch: suspend (webhookId: String, eventId: String) -> WebhookResult<WebhookEvent>,
        /** The route of a chat that sends the event; null when the event could not be written to a file. */
        val draft: (task: WebhookTask, eventId: String, body: String) -> String?,
    )

    internal suspend fun resolve(ports: Ports, webhookId: String, eventId: String, trusted: Boolean): WebhookRoute {
        if (!inFlight.add(eventId)) return WebhookRoute.Ignore
        try {
            // Looked up before the claim: an opened event goes back to its chat, unless that chat is gone.
            val session = ports.opened.sessionId(eventId)?.takeIf { ports.sessionExists(it) }
            // Before the claim, so the same link still works after signing in.
            if (session == null && !ports.signedIn()) return WebhookRoute.Notice(WebhookNotices.Kind.SIGNED_OUT)
            val claimed = session == null && !trusted && ports.opened.claim(eventId, webhookId, ports.now())
            val task = ports.tasks.byWebhook(webhookId)
            return when (step(task, session, claimed, trusted)) {
                Step.OPEN_EXISTING -> WebhookRoute.Session(checkNotNull(session))
                Step.RUN -> run(ports, checkNotNull(task), eventId)
                Step.NEEDS_PROMPT -> WebhookRoute.Notice(WebhookNotices.Kind.NEEDS_PROMPT)
                Step.TURNED_OFF -> WebhookRoute.Notice(WebhookNotices.Kind.TURNED_OFF)
                Step.IGNORE -> WebhookRoute.Ignore
            }
        } finally {
            inFlight.remove(eventId)
        }
    }

    private suspend fun run(ports: Ports, task: WebhookTask, eventId: String): WebhookRoute {
        val kind = when (val result = ports.fetch(task.webhookId, eventId)) {
            is WebhookResult.Ok -> ports.draft(task, eventId, result.value.body.orEmpty())
                ?.let { return WebhookRoute.Draft(it) }
                ?: WebhookNotices.Kind.OFFLINE
            is WebhookResult.Refused -> when (result.why) {
                WebhookResult.Why.SIGNED_OUT -> WebhookNotices.Kind.SIGNED_OUT
                WebhookResult.Why.EVENT_GONE, WebhookResult.Why.NOT_FOUND -> WebhookNotices.Kind.EXPIRED
                else -> WebhookNotices.Kind.OFFLINE
            }
        }
        return WebhookRoute.Notice(kind)
    }

    /** What the draft of an event carries. An event with no content is the prompt alone. */
    internal data class Payload(val text: String, val fileName: String?, val note: String?)

    internal fun payload(prompt: String, body: String): Payload =
        if (body.isBlank()) Payload(prompt, null, null)
        else Payload(WebhookPrompt.build(prompt, body), WebhookPrompt.fileName(body), WebhookPrompt.HIDDEN_NOTE)

    /** Removes the folders of events written more than a week before [nowMs]. */
    internal fun prune(events: File, nowMs: Long) {
        events.listFiles().orEmpty()
            .filter { nowMs - it.lastModified() > KEEP_MS }
            .forEach { it.deleteRecursively() }
    }

    private fun draft(context: Context, task: WebhookTask, eventId: String, body: String): String? {
        val payload = payload(task.prompt, body)
        val attachment = payload.fileName?.let { name ->
            val events = File(context.cacheDir, "webhook_events")
            prune(events, System.currentTimeMillis())
            // A folder per event keeps the fixed file name from colliding.
            val file = File(events, "$eventId/$name")
            try {
                file.parentFile?.mkdirs()
                file.writeText(body)
            } catch (e: IOException) {
                AppLogger.warning("WebhookTap", "Could not write the event: ${e.javaClass.simpleName}")
                return null
            }
            InputAttachment(
                fileName = name,
                uri = Uri.fromFile(file),
                mimeType = if (name.endsWith(".json")) "application/json" else "text/plain",
                kind = InputAttachment.Kind.DOCUMENT,
            )
        }
        return DeepLinkCoordinator.promptDraftRoute(
            text = payload.text,
            sendOnArrival = true,
            source = SessionSource.AUTOMATION,
            attachments = listOfNotNull(attachment),
            sourceNote = payload.note,
            webhookEventId = eventId,
            webhookTaskId = task.id,
        )
    }

    private suspend fun sessionExists(app: Context, id: String): Boolean {
        val repository = (app as? SenkoApp)?.chatRepositoryOrNull ?: return true
        return runCatching { repository.getSession(id) != null }.getOrDefault(true)
    }
}
