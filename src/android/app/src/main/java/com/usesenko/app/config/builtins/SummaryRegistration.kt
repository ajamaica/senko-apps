package com.usesenko.app.config

import com.usesenko.app.data.repository.EnvVarRepository
import com.usesenko.app.data.repository.ProviderRepository
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

private fun record(vararg entries: Pair<String, Any?>): ConfigValue = ConfigValue.Obj(entries.associate { (key, value) ->
    key to when (value) { null -> ConfigValue.Null; is ConfigValue -> value; is Boolean -> ConfigValue.Bool(value); else -> ConfigValue.Str(value.toString()) }
})
internal fun registerSummaryBuiltins(r: ConfigRegistry, repo: ProviderRepository, env: EnvVarRepository) {
    r.readBuiltin("providers") { ConfigValue.Arr(repo.instances.map { p -> record(
        "id" to p.id, "label" to p.label, "providerType" to p.providerType.name, "credentialType" to p.credentialType.name,
        "isEnabled" to p.isEnabled, "customBaseURL" to p.customBaseURL, "useResponsesAPI" to p.useResponsesAPI,
        "appendV1Suffix" to p.appendV1Suffix, "azureMode" to p.azureMode,
    ) }) }
    r.readBuiltin("models") { ConfigValue.Arr(repo.config.value.modelEntries.map { entry ->
        val p = repo.instance(entry.providerInstanceId)
        record("entry_id" to entry.id, "model_id" to entry.model.id, "display_name" to entry.model.displayName,
            "provider_id" to entry.providerInstanceId, "provider_label" to p?.label, "provider_type" to p?.providerType?.name,
            "is_custom" to entry.isCustom, "is_hidden" to entry.isHidden)
    }) }
    r.readBuiltin("groups") { ConfigValue.Arr(repo.config.value.modelGroups.map { group ->
        val entries = group.memberEntryIds.map { id ->
            val entry = repo.config.value.modelEntries.firstOrNull { it.id == id }
            if (entry == null) record("entry_id" to id, "missing" to true) else record(
                "entry_id" to id, "model_id" to entry.model.id, "display_name" to entry.model.displayName,
                "provider_id" to entry.providerInstanceId, "provider_label" to repo.instance(entry.providerInstanceId)?.label)
        }
        record("id" to group.id, "name" to group.name, "strategy" to group.strategy.name,
            "fallback_strategy" to group.fallbackStrategy.name, "entries" to ConfigValue.Arr(entries))
    }) }
    r.readBuiltin("envvars") {
        val date = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }
        ConfigValue.Arr(env.entries.value.map { record("key" to it.key, "note" to it.note, "created_at" to date.format(Date(it.createdAt))) })
    }
}
