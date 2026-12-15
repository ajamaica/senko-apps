package com.usesenko.app.backup

import com.usesenko.app.ui.editor.host.DocumentRef
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/** Backup wire shape for a session's `documentRef`: a nested `{kind,id,name}` object (as iOS writes it); a JSON string is also read. */
internal object DocumentRefBackup {
    fun encode(json: String?): JsonElement {
        val ref = json?.let(DocumentRef::fromJson) ?: return JsonNull
        return JsonObject(linkedMapOf("kind" to JsonPrimitive(ref.kind), "id" to JsonPrimitive(ref.id), "name" to JsonPrimitive(ref.name)))
    }

    /** The Room column value (the `toJson()` string), or null when absent or unreadable. */
    fun decode(element: JsonElement?): String? = when (element) {
        is JsonObject -> {
            val kind = (element["kind"] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
            val id = (element["id"] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
            val name = (element["name"] as? JsonPrimitive)?.takeIf { it.isString }?.contentOrNull
            if (kind == null || id == null || name == null) null else DocumentRef(kind, id, name).toJson()
        }
        is JsonPrimitive -> if (element is JsonNull) null else element.contentOrNull?.let(DocumentRef::fromJson)?.toJson()
        else -> null
    }
}
