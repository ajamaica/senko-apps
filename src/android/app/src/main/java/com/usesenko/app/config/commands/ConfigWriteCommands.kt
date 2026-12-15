package com.usesenko.app.config

import org.json.JSONArray
import org.json.JSONObject
import com.usesenko.app.config.CommandResults.failure
import com.usesenko.app.config.CommandResults.isEnabled
import com.usesenko.app.config.CommandResults.disabledErrorEnvelope
import com.usesenko.app.config.CommandResults.unavailableErrorEnvelope
import com.usesenko.app.config.CommandResults.unknown
import com.usesenko.app.config.CommandResults.accessDenied
import com.usesenko.app.config.CommandResults.AUDIT_URL
import com.usesenko.app.config.audit.*
import com.usesenko.app.config.confirm.*
import com.usesenko.app.util.SecretRedaction
import kotlinx.coroutines.runBlocking
import java.util.UUID

internal object ConfigWriteCommands {
    private data class Edit(
        val path: String, val name: String, val risk: ConfigRisk, val verb: String,
        var before: ConfigValue, val after: ConfigValue, var auditAfter: ConfigValue,
        val apply: () -> String?,
        val snapshot: (() -> ConfigValue)? = null,
    )
    private class RejectedInput(val envelope: JSONObject) : Exception()
    private fun invalid(reason: String): Nothing = throw RejectedInput(failure("invalid_value", reason))
    private fun decode(raw: String, path: String): ConfigValue {
        val value = ConfigValue.decode(raw) ?: invalid("Value JSON is not parseable for '$path'.")
        // Every write, whatever its verb, passes here: a text that was shown with a hidden part is never stored.
        redactedValueRefusal(path, value)?.let { throw RejectedInput(it) }
        return value
    }
    /**
     * Reads, results and the history show an address with `•••` where its user-info, query values or fragment
     * were. A value that carries such a mark is that display, not the setting, and must not be written back.
     */
    fun redactedValueRefusal(path: String, value: ConfigValue): JSONObject? {
        // A key or token is shown as a fixed text; that text set as the key would replace the key with it.
        val keyField = path.substringAfterLast('.') in ConfigValue.SECRET_KEYS
        if ((keyField && value == ConfigValue.Str(ConfigValue.HIDDEN_SECRET)) || value.holdsHiddenSecretDisplay()) {
            return failure("redacted_value",
                "The value for '$path' is '${ConfigValue.HIDDEN_SECRET}', which is how a stored key or token is displayed, not the key itself, " +
                    "so it was not written. Leave the setting as it is, or ask the user for the real key.",
                "I can't write that key: it was hidden from me. Nothing was changed.")
        }
        // The registry does not say which fields hold addresses, so this looks at the shape of the text in any field:
        // the mark inside an address. The mark anywhere else (a note, a prompt, a label) is ordinary text and is written.
        if (!value.holdsHiddenAddressPart()) return null
        return failure("redacted_value",
            "The value for '$path' contains '${SecretRedaction.MASK}', which marks a part of an address that was hidden when it was shown " +
                "(user-info, a query value or a fragment). That is not the real value, so it was not written. " +
                "Leave the setting as it is, or ask the user for the complete address.",
            "I can't write that address: part of it was hidden from me. Nothing was changed.")
    }
    private fun masked(path: String, value: ConfigValue): ConfigValue =
        if (path.substringAfterLast('.') in ConfigValue.SECRET_KEYS && value is ConfigValue.Str &&
            value.value.isNotEmpty() && !value.value.startsWith("$$")) ConfigValue.Str(ConfigValue.HIDDEN_SECRET) else value
    private fun prepare(item: JSONObject): Edit {
        val rawPath = item.optString("path", "")
        val verb = when { rawPath.endsWith(".append") -> "append"; rawPath.endsWith(".remove") -> "remove"; else -> "set" }
        val path = if (verb == "set") rawPath else rawPath.substringBeforeLast('.')
        val registry = ConfigRegistry.get()
        val collection = if (verb != "set") registry.collection(path) else null
        if (collection != null) {
            val input = decode(item.optString("value_json", ""), rawPath)
            if (verb == "append" && !collection.addable || verb == "remove" && !collection.removable)
                throw RejectedInput(failure("permission_denied", "Collection '$path' does not allow .$verb."))
            if (verb == "append") {
                try { collection.addPayloadSchema.validate(input) } catch (e: Exception) { throw RejectedInput(failure("validation_failed", e.message ?: "")) }
                return Edit(rawPath, collection.displayName, collection.risk, "add", ConfigValue.Null, input, input.redactingSecrets(), apply = { collection.add(input) })
            }
            val id = (input as? ConfigValue.Str)?.value ?: invalid("invalid_value: $rawPath expects a string entry id.")
            return Edit(rawPath, collection.displayName, collection.risk, "remove", ConfigValue.Null, input, input,
                apply = { collection.remove(id); null },
                snapshot = {
                    val values = linkedMapOf<String, ConfigValue>("entry_id" to ConfigValue.Str(id))
                    collection.fields(id).forEach { field ->
                        values[field.path.substringAfterLast('.')] = runCatching { field.read() }.getOrDefault(ConfigValue.Null)
                    }
                    ConfigValue.Obj(values)
                })
        }
        val field = registry.resolveField(path) ?: throw RejectedInput(unknown(rawPath))
        field.unavailableReason?.let { throw RejectedInput(unavailableErrorEnvelope(path, it)) }
        if (field.access != ConfigAccess.READWRITE) throw RejectedInput(accessDenied(field))
        val input = decode(item.optString("value_json", ""), rawPath)
        val old = runCatching { field.read() }.getOrDefault(ConfigValue.Null)
        val updated = if (verb != "set") {
            val schema = field.valueSchema as? ConfigSchema.Array ?: invalid("'.$verb' is only valid on array-typed fields; '$path' is not an array.")
            val elements = (old as? ConfigValue.Arr)?.value ?: emptyList()
            if (verb == "append") {
                try { schema.inner.validate(input) } catch (e: Exception) { throw RejectedInput(failure("validation_failed", e.message ?: "")) }
                ConfigValue.Arr(elements + input)
            } else {
                val remaining = elements.filterNot { it.jsonString() == input.jsonString() }
                if (remaining.size == elements.size) throw RejectedInput(failure("not_found", "No occurrence of value ${input.jsonString()} in '$path'."))
                ConfigValue.Arr(remaining)
            }
        } else input
        try { field.valueSchema.validate(updated) } catch (e: Exception) { throw RejectedInput(failure("validation_failed", e.message ?: "")) }
        return Edit(path, field.displayName, field.risk, "set", old, updated, masked(path, updated), apply = { field.write(updated); null })
    }
    /** One row of the confirmation. A value that is a URL is shown without its user-info and its query values. */
    fun confirmationItem(name: String, path: String, verb: String, risk: ConfigRisk, before: ConfigValue, after: ConfigValue, auditAfter: ConfigValue) =
        PendingConfigChangeItem(displayName = name, path = path,
            oldDisplay = when (verb) { "add" -> ""; "remove" -> after.redactingUrls().displayString; else -> before.redactingUrls().displayString },
            newDisplay = if (verb == "remove") "" else auditAfter.redactingUrls().displayString, verb = verb, risk = risk)
    /** The earlier and the new value as the history keeps them: a URL without its user-info and its query values. */
    fun recordedValues(before: ConfigValue, auditAfter: ConfigValue): Pair<String, String> =
        before.redactingUrls().jsonString() to auditAfter.redactingUrls().jsonString()
    fun writeFields(items: JSONArray, caption: String?, actorRaw: String, sessionId: String?): JSONObject =
        if (!isEnabled()) disabledErrorEnvelope() else runBlocking { performWriteBatch(items, caption, actorRaw, sessionId, false) }

    suspend fun performWriteBatch(items: JSONArray, caption: String?, actorRaw: String, sessionId: String?, skipConfirmation: Boolean): JSONObject {
        val edits = try { (0 until items.length()).mapNotNull { items.optJSONObject(it) }.map(::prepare) }
            catch (error: RejectedInput) { return error.envelope }
        val rows = edits.map { confirmationItem(it.name, it.path, it.verb, it.risk, it.before, it.after, it.auditAfter) }
        val outcome = if (skipConfirmation) ConfirmOutcome.Approved(rows) else ConfigConfirmationGate.requestConfirmation(PendingConfigChange(items = rows, caption = caption))
        val log = ConfigAuditLog.get()
        fun record(edit: Edit, status: ConfigAuditStatus): String {
            val now = System.currentTimeMillis()
            val id = UUID.randomUUID().toString()
            val (old, new) = recordedValues(edit.before, edit.auditAfter)
            log.append(ConfigAuditEntry(id, now, ConfigAuditActor.fromRaw(actorRaw), sessionId, edit.path.substringBefore('.'), edit.path,
                old, new, if (status == ConfigAuditStatus.TIMEOUT) null else now, status, null, caption))
            return id
        }
        when (outcome) {
            ConfirmOutcome.Rejected -> { edits.forEach { record(it, ConfigAuditStatus.REJECTED) }; return failure("user_rejected", "User cancelled the change.", "Change cancelled.") }
            ConfirmOutcome.TimedOut -> { edits.forEach { record(it, ConfigAuditStatus.TIMEOUT) }; return failure("timeout", "Confirmation timed out after 120s.", "I waited but you didn't confirm the change. Tap me again if you want me to retry.") }
            is ConfirmOutcome.Approved -> {
                val applied = JSONArray()
                val ids = JSONArray()
                var firstFailure: ConfigError? = null
                // The confirmation UI returns decisions in row order; never execute its display values.
                edits.take(outcome.items.size).forEachIndexed { index, edit ->
                    // Collection payloads remain redacted even when approval is refused or expires.
                    if (!outcome.items[index].isApproved) record(edit, ConfigAuditStatus.REJECTED)
                    else try {
                        edit.snapshot?.let { snapshot ->
                            edit.before = snapshot()
                            edit.auditAfter = ConfigValue.Null
                        }
                        edit.apply()?.let { id ->
                            edit.auditAfter = ConfigValue.Obj(((edit.auditAfter as? ConfigValue.Obj)?.value ?: emptyMap()) + ("entry_id" to ConfigValue.Str(id)))
                        }
                        ids.put(record(edit, ConfigAuditStatus.APPLIED))
                        applied.put(JSONObject().put("path", edit.path).put("display_name", edit.name).put("old", edit.before.redactingUrls().displayString)
                            .put("new", if (edit.verb == "remove") "" else edit.auditAfter.redactingUrls().displayString))
                    } catch (error: Exception) { if (error is ConfigError && firstFailure == null) firstFailure = error }
                }
                if (applied.length() > 0) return JSONObject().put("ok", true).put("applied", applied).put("audit_ids", ids).put("audit_url", AUDIT_URL)
                    .put("user_message", "Settings updated. Review or revert at [Logs → Config Changes]($AUDIT_URL).")
                firstFailure?.let { return failure(when (it) { is ConfigError.PermissionDenied -> "permission_denied"; is ConfigError.AlreadyExists -> "already_exists"; else -> "invalid_value" }, it.message ?: it.toString()) }
                return failure("all_rejected", "User rejected every row.", "No changes applied.")
            }
        }
    }
}
