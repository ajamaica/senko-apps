package com.usesenko.app.provider

import com.usesenko.app.util.SecretRedaction
import org.json.JSONObject

/**
 * What a log line may say about one event of a model's stream. The app log is
 * a file the user can share, at every level, so a line names the kind of an
 * event and gives its size; the text of a reply, of the thinking and of tool
 * arguments never appears.
 */
internal object StreamEventLog {
    private const val KIND_MAX = 48

    /** A word the server sent (an event type, a role, a finish reason) as a plain short word: letters, digits, `._-`. */
    fun word(value: String?): String = value.orEmpty().takeWhile { it.isLetterOrDigit() || it == '.' || it == '_' || it == '-' }.take(KIND_MAX)

    /** The line for an event that was read: its kind and the length of its payload. */
    fun event(event: JSONObject, payloadLength: Int): String {
        val kind = word(event.optString("type", "")).ifEmpty { word(event.optString("object", "")) }.ifEmpty { "-" }
        return "SSE event type=$kind len=$payloadLength"
    }

    /** The line for a payload that is not JSON: the class of the failure and its position, and the payload's length. */
    fun unreadable(error: Throwable, payloadLength: Int): String =
        "SSE JSON parse failed: ${SecretRedaction.parseFailure(error)} payloadLen=$payloadLength"

    /** A usage block as its numbers only, one level of nesting deep: `{input_tokens=5, details.cached_tokens=2}`. */
    fun counts(usage: JSONObject): String = buildList {
        for (name in usage.keys().asSequence().toList().sorted()) {
            when (val value = usage.opt(name)) {
                is Number -> add("${word(name)}=$value")
                is JSONObject -> for (inner in value.keys().asSequence().toList().sorted()) {
                    (value.opt(inner) as? Number)?.let { add("${word(name)}.${word(inner)}=$it") }
                }
            }
        }
    }.joinToString(", ", "{", "}")

    /** An error as a line may carry it: a parse failure by class and position, anything else masked and cut. */
    fun failure(error: Throwable): String = error.javaClass.simpleName + ": " +
        if (error is org.json.JSONException) SecretRedaction.parseFailure(error) else SecretRedaction.errorAnswer(error.message.orEmpty(), 200)
}
