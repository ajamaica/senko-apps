package com.usesenko.app.debug

import org.json.JSONArray
import org.json.JSONObject

/** Process-local diagnostic history read by the debug RPC; nothing records into it at present. */
object LLMRequestLog {
    data class Entry(
        val provider: String,
        val timestamp: Long,
        val requestURL: String,
        val requestMethod: String,
        val requestHeaders: Map<String, String>,
        val requestBody: String,
        val durationMs: Long,
        val responseStatusCode: Int,
        val responseBody: String,
        val usage: JSONObject?,
    )

    private val history = java.util.ArrayDeque<Entry>(20)

    fun getAll(): List<Entry> = synchronized(history) { history.toList() }

    fun getLast(n: Int): List<Entry> = getAll().takeLast(n)

    fun clear() { synchronized(history) { history.clear() } }

    fun toJSON(last: Int? = null): JSONObject {
        val snapshot = if (last == null) getAll() else getLast(last)
        val requests = JSONArray()
        snapshot.forEach { record ->
            requests.put(JSONObject().apply {
                put("provider", record.provider)
                put("timestamp", record.timestamp)
                put("requestURL", record.requestURL)
                put("requestMethod", record.requestMethod)
                put("requestHeaders", JSONObject(record.requestHeaders))
                put("requestBody", runCatching<Any> { JSONObject(record.requestBody) }.getOrDefault(record.requestBody))
                put("durationMs", record.durationMs)
                put("responseStatusCode", record.responseStatusCode)
                put("responseBody", record.responseBody)
                put("usage", record.usage)
            })
        }
        return JSONObject().put("count", snapshot.size).put("requests", requests)
    }
}
