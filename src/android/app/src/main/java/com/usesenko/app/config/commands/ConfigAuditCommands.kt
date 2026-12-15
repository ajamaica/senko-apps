package com.usesenko.app.config

import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.config.CommandResults.failure
import com.usesenko.app.config.CommandResults.isEnabled
import com.usesenko.app.config.CommandResults.disabledErrorEnvelope
import com.usesenko.app.config.audit.*
import com.usesenko.app.util.SecretRedaction
import kotlinx.coroutines.runBlocking
import java.text.SimpleDateFormat
import java.util.*

internal object ConfigAuditCommands {
    private fun timestamp(value: Long): String = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.format(Date(value))
    private fun entryJSON(entry: ConfigAuditEntry): JSONObject = JSONObject().put("id", entry.id).put("at", timestamp(entry.at))
        .put("actor", entry.actor.raw).put("scope", entry.scope).put("key", entry.key).put("old", shownValue(entry.oldValueJSON))
        .put("new", shownValue(entry.newValueJSON)).put("status", entry.status.raw).put("session_id", entry.sessionId)
        .put("confirmed_at", entry.confirmedAt?.let(::timestamp)).put("revert_of", entry.revertOf).put("caption", entry.caption)
    /** A recorded value as it is handed out: entries from before URLs were redacted on recording are redacted here. The file is not rewritten. */
    fun shownValue(recorded: String): String {
        val value = ConfigValue.decode(recorded) ?: return recorded
        val shown = value.redactingUrls()
        return if (shown == value) recorded else shown.jsonString()
    }
    /** A value recorded with a hidden part is not the value that was set, so it cannot be written back. */
    /** False for an entry whose earlier value was recorded with a hidden address part: that text is not the value that was set. */
    fun canBePutBack(entry: ConfigAuditEntry): Boolean =
        !(ConfigValue.decode(entry.oldValueJSON)?.holdsHiddenAddressPart() ?: SecretRedaction.holdsHiddenAddressPart(entry.oldValueJSON))
    fun revertRefusal(entry: ConfigAuditEntry): JSONObject? =
        if (canBePutBack(entry)) null else failure("not_revertable",
            "The earlier value of '${entry.key}' was recorded with a hidden part ('${SecretRedaction.MASK}') and cannot be put back. " +
                "Ask the user to set the complete value by hand.")
    fun auditList(limit: Int, scope: String?): JSONObject {
        if (!isEnabled()) return disabledErrorEnvelope()
        val log = ConfigAuditLog.get(); val entries = log.recent(limit, scope); val usage = log.usage()
        return JSONObject().put("ok", true).put("count", entries.size).put("capacity", usage.capacity).put("total_used", usage.count).put("entries", JSONArray(entries.map(::entryJSON)))
    }
    fun auditGet(id: String): JSONObject = if (!isEnabled()) disabledErrorEnvelope() else ConfigAuditLog.get().get(id)?.let { JSONObject().put("ok", true).put("entry", entryJSON(it)) }
        ?: failure("not_found", "No audit entry with id '$id'.")
    fun auditRevert(id: String, actorRaw: String, sessionId: String?, skipConfirmation: Boolean): JSONObject {
        if (!isEnabled()) return disabledErrorEnvelope()
        val log = ConfigAuditLog.get()
        val entry = log.get(id) ?: return failure("not_found", "No audit entry with id '$id'.")
        if (entry.status != ConfigAuditStatus.APPLIED) return failure("not_revertable", "Entry is ${entry.status.raw}; only applied entries can be reverted.")
        val command = JSONObject()
        when {
            entry.key.endsWith(".append") || entry.key.endsWith(".remove") -> {
                val base = entry.key.substringBeforeLast('.')
                if (ConfigRegistry.get().collection(base) == null) return failure("not_revertable", "Collection '$base' no longer registered.")
                if (entry.key.endsWith(".append")) {
                    val recorded = ConfigValue.decode(entry.newValueJSON) as? ConfigValue.Obj
                    val child = recorded?.value?.get("entry_id") as? ConfigValue.Str
                        ?: return failure("not_revertable", "Audit entry missing entry_id; cannot reverse the add.")
                    command.put("path", "$base.remove").put("value_json", child.jsonString())
                } else {
                    val recorded = ConfigValue.decode(entry.oldValueJSON) as? ConfigValue.Obj
                        ?: return failure("not_revertable", "Audit entry missing old-value snapshot; cannot reverse the remove.")
                    // Preserve the Android snapshot projection. Other collection types may
                    // refuse this payload; their historical undo limitations are documented.
                    val payload = linkedMapOf<String, ConfigValue>()
                    for ((stored, input) in listOf("providerInstanceId" to "instance_id", "modelId" to "model_id", "displayName" to "display_name")) {
                        recorded.value[stored]?.let { payload[input] = it }
                    }
                    command.put("path", "$base.append").put("value_json", ConfigValue.Obj(payload).jsonString())
                }
            }
            else -> {
                val field = ConfigRegistry.get().resolveField(entry.key)
                if (field?.revertable != true) return failure("not_revertable", "Field '${entry.key}' no longer registered, or doesn't support revert.")
                revertRefusal(entry)?.let { return it }
                command.put("path", entry.key).put("value_json", entry.oldValueJSON)
            }
        }
        val items = JSONArray().put(command)
        val result = runBlocking { ConfigWriteCommands.performWriteBatch(items, "senko-config audit revert ${id.take(8)}", actorRaw, sessionId, skipConfirmation) }
        if (result.optBoolean("ok")) log.markReverted(id)
        return result
    }
}
