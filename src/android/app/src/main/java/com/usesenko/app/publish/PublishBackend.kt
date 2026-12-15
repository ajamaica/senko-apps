package com.usesenko.app.publish

import com.usesenko.app.managed.SenkoApiClient
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStream
import java.util.Base64

/**
 * A failure the agent is told about. [code] and [exit] follow the table in
 * src/shared/publish/README.md; [message] is the backend's own text when it sent one.
 */
internal class PublishException(
    val code: String, message: String, val exit: Int,
    /** The HTTP status of the reply this came from; 0 when it is not from a reply. */
    val status: Int = 0,
) : Exception(message) {
    companion object {
        const val EXIT_USAGE = 2
        const val EXIT_NEEDS_USER = 3
        const val EXIT_CANCELLED = 4
        const val EXIT_UNAVAILABLE = 5
        const val EXIT_NOT_ALLOWED = 6
        const val EXIT_REFUSED = 7
        const val EXIT_BUSY = 8
        const val EXIT_FAILED = 9

        private val notAllowed = setOf("subscription_required", "terms_required", "blocked", "app_limit", "not_found")

        fun usage(message: String) = PublishException("usage", message, EXIT_USAGE)
        fun needsUser() = PublishException(
            "needs_user",
            "Nobody can answer the publish sheet right now. The app is ready; ask the person to open Senko and publish it from the chat.",
            EXIT_NEEDS_USER,
        )
        fun cancelled() = PublishException("cancelled", "The person chose Cancel. Nothing was changed.", EXIT_CANCELLED)
        fun unavailable(message: String = "Publishing is not available right now.") =
            PublishException("unavailable", message, EXIT_UNAVAILABLE)
        fun notAllowed(code: String, message: String) = PublishException(code, message, EXIT_NOT_ALLOWED)
        fun refused(code: String, message: String) = PublishException(code, message, EXIT_REFUSED)
        fun failed(code: String = "publish_failed", message: String = "Publishing is not working right now. Try again.") =
            PublishException(code, message, EXIT_FAILED)

        /** A reply that is not 2xx, by the contract's mapping. */
        fun fromReply(reply: PublishReply): PublishException {
            val error = runCatching { JSONObject(reply.body).getJSONObject("error") }.getOrNull()
            val code = error?.optString("code").orEmpty().ifEmpty { "publish_failed" }
            val message = error?.optString("message").orEmpty().ifEmpty { "Publishing failed (HTTP ${reply.status})." }
            return when {
                // The install's token was refused: for the agent that is "no Senko account", not a bad app.
                reply.status == 401 -> PublishException(
                    "unavailable", "Senko is not set up on this device. Open Settings to finish setup.", EXIT_UNAVAILABLE, reply.status,
                )
                code in notAllowed -> PublishException(code, message, EXIT_NOT_ALLOWED, reply.status)
                code == "deploy_in_progress" -> PublishException(code, message, EXIT_BUSY, reply.status)
                reply.status in 400..499 -> PublishException(code, message, EXIT_REFUSED, reply.status)
                else -> PublishException(code, message, EXIT_FAILED, reply.status)
            }
        }
    }
}

/** One call to the backend. [files] are sent as `"files": [{path, base64}]` next to [fields]. */
internal class PublishCall(
    val method: String,
    val path: String,
    val fields: JSONObject? = null,
    val files: List<PublishFile>? = null,
    val timeoutSeconds: Long = 30,
) {
    private fun parts(): Pair<List<ByteArray>, ByteArray> {
        // The fields come first and "files" last, written by hand: a 20 MB app as one JSON string
        // would be held several times over in memory.
        val head = (fields ?: JSONObject()).toString().dropLast(1)
        val opening = (if (head.length > 1) "$head,\"files\":[" else "$head\"files\":[").toByteArray(Charsets.UTF_8)
        val names = files.orEmpty().mapIndexed { index, file ->
            ((if (index == 0) "" else "\"},") + "{\"path\":${JSONObject.quote(file.path)},\"base64\":\"").toByteArray(Charsets.UTF_8)
        }
        val closing = (if (files.isNullOrEmpty()) "]}" else "\"}]}").toByteArray(Charsets.UTF_8)
        return (listOf(opening) + names) to closing
    }

    val hasBody: Boolean get() = fields != null || files != null

    /** The exact number of bytes [writeTo] writes, so the request can say so up front. */
    fun contentLength(): Long {
        if (files == null) return (fields ?: JSONObject()).toString().toByteArray(Charsets.UTF_8).size.toLong()
        val (leading, closing) = parts()
        return leading.sumOf { it.size.toLong() } + closing.size + files.sumOf { (it.data.size + 2L) / 3 * 4 }
    }

    fun writeTo(output: OutputStream) {
        if (files == null) {
            output.write((fields ?: JSONObject()).toString().toByteArray(Charsets.UTF_8))
            return
        }
        val (leading, closing) = parts()
        val encoder = Base64.getEncoder()
        output.write(leading[0])
        files.forEachIndexed { index, file ->
            output.write(leading[index + 1])
            // Whole groups of three bytes at a time, so the pieces join into one valid base64 text.
            var offset = 0
            while (offset < file.data.size) {
                val end = minOf(offset + CHUNK, file.data.size)
                output.write(encoder.encode(file.data.copyOfRange(offset, end)))
                offset = end
            }
        }
        output.write(closing)
    }

    private companion object { const val CHUNK = 48 * 1024 }
}

internal class PublishReply(val status: Int, val body: String)

/** Sends a call with the install's token. Null means no reply at all: offline, timed out, or no account. */
internal fun interface PublishTransport {
    suspend fun send(call: PublishCall): PublishReply?
}

internal class PublishList(val apps: List<JSONObject>, val limit: Int, val canPublish: Boolean, val termsAccepted: Boolean) {
    /** The app an id or a URL names. An id matches exactly; a URL by its host name alone, whatever follows it. */
    fun find(reference: String): JSONObject? {
        apps.firstOrNull { it.optString("id") == reference }?.let { return it }
        val wanted = host(reference).ifEmpty { return null }
        return apps.firstOrNull { !it.isNull("url") && host(it.optString("url")) == wanted }
    }

    private fun host(value: String): String = value.trim().lowercase().substringAfter("://")
        .substringBefore('/').substringBefore('?').substringBefore('#').substringAfterLast('@').substringBefore(':').trimEnd('.')
}

/** The backend's `/v1/apps` endpoints (docs/SENKO_PUBLISH.md, src/backend/app/publish.py). */
internal class PublishBackend(private val transport: PublishTransport) {
    suspend fun list(): PublishList {
        val reply = transport.send(PublishCall("GET", "/v1/apps")) ?: throw PublishException.unavailable(OFFLINE)
        // The list answers 404 only when publishing is switched off on the backend.
        if (reply.status == 404) throw PublishException.unavailable()
        val json = parse(reply)
        val apps = json.optJSONArray("apps") ?: JSONArray()
        return PublishList(
            (0 until apps.length()).mapNotNull { apps.optJSONObject(it) },
            json.optInt("limit"), json.optBoolean("can_publish"), json.optBoolean("terms_accepted"),
        )
    }

    suspend fun acceptTerms() {
        send(PublishCall("POST", "/v1/apps/terms", JSONObject().put("version", TERMS_VERSION)))
    }

    suspend fun deploy(appId: String?, name: String, deleteClasses: List<String>, files: List<PublishFile>): JSONObject {
        val fields = JSONObject().put("app_id", appId ?: JSONObject.NULL).put("name", name)
            .put("delete_classes", JSONArray(deleteClasses))
        return send(PublishCall("POST", "/v1/apps/deploy", fields, files, DEPLOY_TIMEOUT_SECONDS))
    }

    suspend fun pause(id: String): JSONObject = send(PublishCall("POST", "/v1/apps/$id/pause"))
    suspend fun resume(id: String): JSONObject = send(PublishCall("POST", "/v1/apps/$id/resume"))
    suspend fun delete(id: String) { send(PublishCall("DELETE", "/v1/apps/$id")) }
    suspend fun errors(id: String): JSONArray = send(PublishCall("GET", "/v1/apps/$id/errors")).optJSONArray("errors") ?: JSONArray()

    private suspend fun send(call: PublishCall): JSONObject =
        parse(transport.send(call) ?: throw PublishException.unavailable(OFFLINE))

    private fun parse(reply: PublishReply): JSONObject {
        if (reply.status !in 200..299) throw PublishException.fromReply(reply)
        return runCatching { JSONObject(reply.body) }.getOrElse { throw PublishException.failed() }
    }

    companion object {
        const val TERMS_VERSION = "2026-11"
        /** The backend gives the publisher two minutes; a shorter wait here would report a failure that then succeeds. */
        const val DEPLOY_TIMEOUT_SECONDS = 130L
        private const val OFFLINE = "Senko could not be reached. Check the connection and try again."

        /** The real thing: every call goes out from the app with the install's token, never from the sandbox. */
        fun live(api: SenkoApiClient) = PublishBackend { call -> api.publishCall(call) }
    }
}
