package com.usesenko.app.ui.chat.engine.lifecycle

import org.json.JSONObject

/**
 * What a chat is bound to, as stored in `sessions.model_binding`: a model
 * group (optionally with the member last used in it) or one model entry.
 * Ids are written as they are, without escaping, in a fixed key order.
 */
internal sealed class ModelBinding {

    data class Group(val groupId: String, val lastEntryId: String? = null) : ModelBinding()

    data class Entry(val entryId: String) : ModelBinding()

    fun toJson(): String = when (this) {
        is Group -> if (lastEntryId != null) {
            "{\"type\":\"group\",\"groupId\":\"$groupId\",\"lastEntryId\":\"$lastEntryId\"}"
        } else {
            "{\"type\":\"group\",\"groupId\":\"$groupId\"}"
        }
        is Entry -> "{\"type\":\"entry\",\"entryId\":\"$entryId\"}"
    }

    companion object {

        /**
         * The binding a chat with this selection saves: a group (with its active
         * member when there is one), else the entry, else nothing.
         */
        fun of(groupId: String?, entryId: String?): ModelBinding? = when {
            groupId != null -> Group(groupId, entryId)
            entryId != null -> Entry(entryId)
            else -> null
        }

        /**
         * Reads a stored binding. Null for unreadable text, an unknown type or a
         * missing id; an empty string counts as missing. Throws on text that is
         * not a JSON object.
         */
        fun parse(json: String): ModelBinding? {
            val obj = JSONObject(json)
            fun field(key: String): String? = obj.optString(key).takeIf { obj.has(key) && it.isNotEmpty() }
            return when (field("type")) {
                "group" -> field("groupId")?.let { Group(it, field("lastEntryId")) }
                "entry" -> field("entryId")?.let { Entry(it) }
                else -> null
            }
        }
    }
}
