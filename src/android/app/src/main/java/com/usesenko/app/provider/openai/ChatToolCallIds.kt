package com.usesenko.app.provider.openai

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/** Normalization and request-wide allocation for Chat Completions tool IDs. */
internal object ChatToolCallIds {
    const val MAX_LENGTH = 64

    // Responses history stores call_id|item_id. Keep the call half, including
    // the established call_ + 56 hex digit form for IDs that need shortening.
    fun cap(id: String): String {
        val call = id.substringBefore('|')
        if (call.length <= MAX_LENGTH) return call
        val digest = MessageDigest.getInstance("SHA-256").digest(call.toByteArray(Charsets.UTF_8))
        val hex = "0123456789abcdef"
        return buildString(61) {
            append("call_")
            for (byte in digest.take(28)) {
                val value = byte.toInt() and 255
                append(hex[value ushr 4])
                append(hex[value and 15])
            }
        }
    }

    /**
     * Input IDs have already passed through [cap] during request construction.
     * Mutate only IDs; return the number of renamed declarations for diagnostics.
     * Replies follow the latest declaration of their raw ID, as before.
     */
    fun deduplicate(messages: JSONArray): Int {
        // Reserve the entire namespace first, including unmatched replies: a
        // generated ID must not capture an unrelated result or a later raw ID.
        val reserved = HashSet<String>()
        visit(messages) { _, id, _ -> if (id.isNotEmpty()) reserved.add(id) }
        val latest = HashMap<String, String>()
        val nextSuffix = HashMap<String, Long>()
        var renamed = 0
        visit(messages) { entry, raw, key ->
            if (raw.isNotEmpty()) {
                if (key == "tool_call_id") {
                    val replacement = latest[raw]
                    if (replacement != null && replacement != raw) entry.put("tool_call_id", replacement)
                } else {
                    val replacement = if (raw !in latest) raw else {
                        var suffix = nextSuffix[raw] ?: 2L
                        var candidate: String
                        do {
                            candidate = withSuffix(raw, suffix++)
                        } while (!reserved.add(candidate))
                        nextSuffix[raw] = suffix
                        renamed++
                        candidate
                    }
                    latest[raw] = replacement
                    if (replacement != raw) entry.put("id", replacement)
                }
            }
        }
        return renamed
    }

    private fun visit(messages: JSONArray, action: (JSONObject, String, String) -> Unit) {
        for (index in 0 until messages.length()) {
            val message = messages.optJSONObject(index) ?: continue
            when (message.optString("role")) {
                "assistant" -> {
                    val calls = message.optJSONArray("tool_calls") ?: continue
                    for (callIndex in 0 until calls.length()) {
                        val call = calls.optJSONObject(callIndex) ?: continue
                        action(call, call.optString("id", ""), "id")
                    }
                }
                "tool" -> action(message, message.optString("tool_call_id", ""), "tool_call_id")
            }
        }
    }

    private fun withSuffix(raw: String, number: Long): String {
        val suffix = "-$number"
        var end = minOf(raw.length, MAX_LENGTH - suffix.length)
        // Kotlin lengths count UTF-16 units. Do not split a surrogate pair at
        // the boundary when making room for the suffix.
        if (end > 0 && end < raw.length && raw[end - 1].isHighSurrogate() && raw[end].isLowSurrogate()) end--
        return raw.substring(0, end) + suffix
    }
}
