package com.usesenko.app.webhooks

import android.content.Context
import android.net.Uri
import com.usesenko.app.SenkoApp
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.logging.AppLogger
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

/** The event a draft was made from, written down once the draft becomes a stored chat. */
data class WebhookOrigin(val eventId: String, val taskId: String?) {
    fun record(opened: WebhookOpenedStore, tasks: WebhookTaskStore, sessionId: String) {
        opened.opened(eventId, sessionId)
        taskId?.let { tasks.recordRun(it, sessionId) }
    }
}

/** Starts a webhook event: from its notification's link, or from the app's own event list. */
object WebhookTap {
    enum class Step { OPEN_EXISTING, RUN, NEEDS_PROMPT, TURNED_OFF, IGNORE }

    /** Events being fetched now, so a second tap cannot make a second chat. */
    private val inFlight = ConcurrentHashMap.newKeySet<String>()

    fun step(task: WebhookTask?, openedSession: String?, claimed: Boolean, trusted: Boolean): Step = when {
        openedSession != null -> Step.OPEN_EXISTING
        !trusted && !claimed -> Step.IGNORE
        task == null -> Step.NEEDS_PROMPT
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
            val claimed = session == null && !trusted && ports.opened.claim(eventId, ports.now())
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

    private fun draft(context: Context, task: WebhookTask, eventId: String, body: String): String? {
        val name = WebhookPrompt.fileName(body)
        // A folder per event keeps the fixed file name from colliding.
        val file = File(context.cacheDir, "webhook_events/$eventId/$name")
        try {
            file.parentFile?.mkdirs()
            file.writeText(body)
        } catch (e: IOException) {
            AppLogger.warning("WebhookTap", "Could not write the event: ${e.javaClass.simpleName}")
            return null
        }
        val attachment = InputAttachment(
            fileName = name,
            uri = Uri.fromFile(file),
            mimeType = if (name.endsWith(".json")) "application/json" else "text/plain",
            kind = InputAttachment.Kind.DOCUMENT,
        )
        return DeepLinkCoordinator.promptDraftRoute(
            text = WebhookPrompt.build(task.prompt, body),
            sendOnArrival = true,
            source = SessionSource.AUTOMATION,
            attachments = listOf(attachment),
            sourceNote = WebhookPrompt.SOURCE_NOTE,
            webhookEventId = eventId,
            webhookTaskId = task.id,
        )
    }

    private suspend fun sessionExists(app: Context, id: String): Boolean {
        val repository = (app as? SenkoApp)?.chatRepositoryOrNull ?: return true
        return runCatching { repository.getSession(id) != null }.getOrDefault(true)
    }
}
