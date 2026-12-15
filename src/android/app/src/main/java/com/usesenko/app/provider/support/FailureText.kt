package com.usesenko.app.provider

import com.usesenko.app.util.SecretRedaction
import okhttp3.Response
import org.json.JSONObject

/**
 * What a failed request shows in chat, settings and sign-in: the status, plus the provider's
 * documented error message when the answer has that provider's error shape, masked and cut at
 * [SHOWN]; the status alone for anything else (an HTML proxy page, a stack trace, another
 * JSON). The answer itself, bounded at [KEPT] characters, is kept apart for classification that
 * reads it (context too large, a permanent 503, an OAuth error code), never shown.
 */
object FailureText {
    /** The most of a provider's message that is shown. */
    const val SHOWN = 300

    /** The most of an answer that is read and kept for classification. */
    const val KEPT = 64 * 1024

    enum class Shape {
        /** `error.message`; also a top-level `message` or `detail` string, or a plain-string `error`. */
        OPENAI_COMPATIBLE,
        /** `error.message`, with `error.type` before it. */
        ANTHROPIC,
        /** `error.message` (Google's `{"error":{"code","message","status"}}`). */
        GEMINI,
        /** `error.message`, `error`, `message`, `detail` or `detail.message` (ElevenLabs), `err_msg` (Deepgram). */
        SPEECH,
        /** RFC 6749: `error` with `error_description`; also `error.message`. */
        OAUTH,
    }

    /** The answer of a failed [response], at most [KEPT] characters; the rest is not read. */
    fun read(response: Response): String {
        val source = response.body?.source() ?: return ""
        return try {
            source.request(KEPT.toLong())
            source.buffer.readUtf8(minOf(source.buffer.size, KEPT.toLong()))
        } catch (_: java.io.IOException) {
            source.buffer.readUtf8(minOf(source.buffer.size, KEPT.toLong()))
        }
    }

    /** [raw] cut at [KEPT] characters. */
    fun bounded(raw: String): String = if (raw.length > KEPT) raw.substring(0, KEPT) else raw

    /** The provider's own message in [raw], masked and cut, or null when [raw] is not that [shape]. */
    fun message(raw: String, shape: Shape): String? {
        val json = runCatching { JSONObject(bounded(raw).trim()) }.getOrNull() ?: return null
        val error = json.opt("error")
        fun JSONObject.text(name: String): String? = (opt(name) as? String)?.trim()?.takeIf { it.isNotEmpty() }
        val nested = (error as? JSONObject)?.text("message")
        val found = when (shape) {
            Shape.GEMINI -> nested
            Shape.ANTHROPIC -> nested?.let { message ->
                StreamEventLog.word((error as JSONObject).text("type")).takeIf { it.isNotEmpty() }?.let { type -> "[$type] $message" } ?: message
            }
            Shape.OPENAI_COMPATIBLE -> nested ?: json.text("message") ?: json.text("detail") ?: (error as? String)?.trim()?.takeIf { it.isNotEmpty() }
            Shape.SPEECH -> nested ?: (error as? String)?.trim()?.takeIf { it.isNotEmpty() } ?: json.text("message")
                ?: json.text("detail") ?: json.optJSONObject("detail")?.text("message") ?: json.text("err_msg")
            Shape.OAUTH -> {
                val code = (error as? String)?.trim()?.takeIf { it.isNotEmpty() }
                val description = json.text("error_description")
                when {
                    code != null && description != null -> "$code: $description"
                    else -> code ?: description ?: nested
                }
            }
        } ?: return null
        return SecretRedaction.errorAnswer(found, SHOWN)
    }

    /** The most of a plain-text answer's one line that is shown. */
    const val PLAIN_LINE = 200

    /**
     * A local server's or proxy's short answer: when [contentType] is `text/plain` and [raw] is
     * one line of at most [PLAIN_LINE] characters, that line with control characters removed and
     * masked; null otherwise (several lines, HTML, JSON without the error shape, anything long).
     */
    fun plainLine(raw: String, contentType: String?): String? {
        if (contentType?.substringBefore(';')?.trim()?.equals("text/plain", ignoreCase = true) != true) return null
        val text = bounded(raw).trim()
        if (text.isEmpty() || text.length > PLAIN_LINE || '\n' in text || '\r' in text) return null
        val clean = text.filterNot { it.code < 0x20 || it.code in 0x7f..0x9f }.trim()
        return clean.takeIf { it.isNotEmpty() }?.let { SecretRedaction.errorAnswer(it, PLAIN_LINE) }
    }

    /**
     * `HTTP <status>`, then `: <message>` when [raw] has the provider's error shape, or is a short
     * one-line `text/plain` answer ([plainLine]).
     */
    fun shown(status: Int, raw: String, shape: Shape, contentType: String? = null): String =
        (message(raw, shape) ?: plainLine(raw, contentType))?.let { "HTTP $status: $it" } ?: "HTTP $status"
}
