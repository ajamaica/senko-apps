package com.usesenko.app.webhooks

import android.content.Context
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.publish.PublishCall
import com.usesenko.app.publish.PublishReply
import org.json.JSONObject
import java.time.OffsetDateTime

/** A webhook as the server knows it. [url] is only given when it is made: by create and regenerate. */
data class RemoteWebhook(
    val id: String, val name: String, val enabled: Boolean,
    val createdAt: String, val lastEventAt: String?, val eventCount: Int, val url: String?,
)

/** One received event. [body] is only given when the event is fetched by itself. */
data class WebhookEvent(
    val id: String, val receivedAtMs: Long, val contentType: String,
    val size: Int, val truncated: Boolean, val body: String?,
)

sealed class WebhookResult<out T> {
    data class Ok<T>(val value: T) : WebhookResult<T>()
    data class Refused(val why: Why) : WebhookResult<Nothing>()
    enum class Why { SUBSCRIPTION, LIMIT, NOT_FOUND, EVENT_GONE, SIGNED_OUT, OFFLINE, SERVER }
}

/** Sends a call with the install's token. Null means no reply at all. */
internal fun interface WebhookTransport {
    suspend fun call(method: String, path: String, fields: JSONObject?): PublishReply?
}

/** A push registration still to be taken off the server, with the token that can do it. */
internal data class DeviceRemoval(val pushToken: String, val accessToken: String)

/**
 * For sign-out: forgets this device's push token at once and says whether the server can be told. It can
 * only with an access token that works as it is; otherwise the next registration moves the push token.
 */
internal fun takeDeviceRemoval(store: WebhookOpenedStore, accessToken: String?, stillValid: Boolean): DeviceRemoval? {
    val pushToken = store.pushToken ?: return null
    store.pushToken = null
    return if (accessToken != null && stillValid) DeviceRemoval(pushToken, accessToken) else null
}

/** The backend's `/v1/webhooks` and `/v1/push/devices` endpoints (src/backend/app/webhooks.py). */
internal class WebhookBackend(private val transport: WebhookTransport) {
    /** Whether the account may make webhooks, and the ones it has. */
    suspend fun list(): WebhookResult<Pair<Boolean, List<RemoteWebhook>>> = send("GET", WEBHOOKS) { body ->
        val json = JSONObject(body)
        val rows = json.getJSONArray("webhooks")
        json.getBoolean("subscriber") to (0 until rows.length()).map { webhook(rows.getJSONObject(it)) }
    }

    suspend fun create(name: String): WebhookResult<RemoteWebhook> =
        send("POST", WEBHOOKS, JSONObject().put("name", name)) { webhook(JSONObject(it)) }

    /** Changes what is not null. */
    suspend fun update(id: String, name: String?, enabled: Boolean?): WebhookResult<RemoteWebhook> {
        if (!isId(id)) return notFound
        val fields = JSONObject()
        name?.let { fields.put("name", it) }
        enabled?.let { fields.put("enabled", it) }
        return send("PATCH", "$WEBHOOKS/$id", fields) { webhook(JSONObject(it)) }
    }

    suspend fun regenerate(id: String): WebhookResult<RemoteWebhook> =
        if (!isId(id)) notFound else send("POST", "$WEBHOOKS/$id/regenerate") { webhook(JSONObject(it)) }

    suspend fun delete(id: String): WebhookResult<Unit> =
        if (!isId(id)) notFound else send("DELETE", "$WEBHOOKS/$id") {}

    suspend fun events(id: String): WebhookResult<List<WebhookEvent>> =
        if (!isId(id)) notFound else send("GET", "$WEBHOOKS/$id/events") { body ->
            val rows = JSONObject(body).getJSONArray("events")
            (0 until rows.length()).map { event(rows.getJSONObject(it)) }
        }

    suspend fun event(id: String, eventId: String): WebhookResult<WebhookEvent> =
        if (!isId(id) || !isId(eventId)) notFound
        else send("GET", "$WEBHOOKS/$id/events/$eventId") { event(JSONObject(it)) }

    suspend fun registerDevice(token: String): WebhookResult<Unit> =
        send("PUT", DEVICES, device(token).put("environment", "production")) {}

    suspend fun removeDevice(token: String): WebhookResult<Unit> = send("DELETE", DEVICES, device(token)) {}

    private fun device(token: String) = JSONObject().put("platform", "android").put("token", token)

    /** [read] turns the body of a 2xx reply into the answer; a body it cannot read is the server's fault. */
    private suspend fun <T> send(
        method: String, path: String, fields: JSONObject? = null, read: (String) -> T,
    ): WebhookResult<T> {
        val reply = transport.call(method, path, fields) ?: return WebhookResult.Refused(WebhookResult.Why.OFFLINE)
        if (reply.status !in 200..299) return WebhookResult.Refused(why(reply))
        return runCatching<WebhookResult<T>> { WebhookResult.Ok(read(reply.body)) }
            .getOrDefault(WebhookResult.Refused(WebhookResult.Why.SERVER))
    }

    private fun why(reply: PublishReply): WebhookResult.Why {
        val code = runCatching { JSONObject(reply.body).getJSONObject("error").getString("code") }.getOrNull()
        return when {
            reply.status == 401 -> WebhookResult.Why.SIGNED_OUT
            reply.status == 402 -> WebhookResult.Why.SUBSCRIPTION
            reply.status == 409 && code == "webhook_limit" -> WebhookResult.Why.LIMIT
            reply.status == 404 && code == "event_gone" -> WebhookResult.Why.EVENT_GONE
            reply.status == 404 -> WebhookResult.Why.NOT_FOUND
            else -> WebhookResult.Why.SERVER
        }
    }

    private fun webhook(o: JSONObject) = RemoteWebhook(
        id = o.getString("id"),
        name = o.getString("name"),
        enabled = o.getBoolean("enabled"),
        createdAt = o.getString("created_at"),
        lastEventAt = o.text("last_event_at"),
        eventCount = o.getInt("event_count"),
        url = o.text("url"),
    )

    private fun event(o: JSONObject) = WebhookEvent(
        id = o.getString("id"),
        receivedAtMs = OffsetDateTime.parse(o.getString("received_at")).toInstant().toEpochMilli(),
        contentType = o.getString("content_type"),
        size = o.getInt("size"),
        truncated = o.getBoolean("truncated"),
        body = o.text("body"),
    )

    /** Null for a missing field and for JSON null, which `optString` would turn into text. */
    private fun JSONObject.text(name: String): String? = if (isNull(name)) null else getString(name)

    /** Ids go into paths, so only the server's own shape is let through. */
    companion object {
        private const val WEBHOOKS = "/v1/webhooks"
        private const val DEVICES = "/v1/push/devices"
        private val uuid = Regex("[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}")
        private val notFound = WebhookResult.Refused(WebhookResult.Why.NOT_FOUND)

        /** Ids go into paths and links, so only the server's own shape is let through. */
        fun isId(value: String) = uuid.matches(value)

        /** Goes through `publishCall`, which hands back refusals and leaves the allowance notice alone. */
        fun live(context: Context): WebhookBackend {
            val api = SenkoApiClient.get(context)
            return WebhookBackend { method, path, fields -> api.publishCall(PublishCall(method, path, fields)) }
        }
    }
}
