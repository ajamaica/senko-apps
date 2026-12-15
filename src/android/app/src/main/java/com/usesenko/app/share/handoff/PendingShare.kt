package com.usesenko.app.share

import org.json.JSONArray
import org.json.JSONObject

/** Items retained between the Android share entry point and the chat composer. */
data class PendingShare(val items: List<Item>, val timestampMs: Long) {
    data class Item(val kind: Kind, val value: String) {
        enum class Kind(val wire: String) { INLINE_TEXT("inlineText"), ATTACHMENT("attachment") }
    }

    fun toJson(): JSONObject = JSONObject().put("items", JSONArray().also { array ->
        items.forEach { array.put(JSONObject().put("kind", it.kind.wire).put("value", it.value)) }
    }).put("timestamp", timestampMs)

    companion object {
        fun fromJson(json: JSONObject): PendingShare? {
            val array = json.optJSONArray("items") ?: return null
            val items = (0 until array.length()).mapNotNull { index ->
                val row = array.getJSONObject(index)
                val kind = Item.Kind.entries.firstOrNull { it.wire == row.optString("kind") } ?: return@mapNotNull null
                val value = row.optString("value").takeIf { it.isNotEmpty() } ?: return@mapNotNull null
                Item(kind, value)
            }
            return items.takeIf { it.isNotEmpty() }?.let { PendingShare(it, json.optLong("timestamp", System.currentTimeMillis())) }
        }
    }
}
