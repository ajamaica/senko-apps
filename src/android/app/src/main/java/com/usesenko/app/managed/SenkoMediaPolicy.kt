package com.usesenko.app.managed

import com.usesenko.app.data.model.ProviderConfig
import org.json.JSONObject

/** Select managed capabilities from the chat's resolved provider, never from a shared media group. */
internal object SenkoMediaPolicy {
    fun usesSenko(config: ProviderConfig, bindingJson: String?, legacyModelId: String?, useDefault: Boolean): Boolean {
        val binding = bindingJson?.let { runCatching { JSONObject(it) }.getOrNull() }
        val reference = when (binding?.optString("type")) {
            "entry" -> binding.optString("entryId")
            "group" -> binding.optString("lastEntryId").takeIf { it.isNotBlank() }
                ?: config.modelGroups.find { it.id == binding.optString("groupId") }?.let { group ->
                    // Older bindings omit lastEntryId. Resolve only the saved chat model
                    // within this group; never borrow the global default's privileges.
                    config.modelEntries.filter {
                        it.id in group.memberEntryIds && it.model.id == legacyModelId
                    }.singleOrNull()?.id
                }
            else -> if (legacyModelId != null) {
                config.modelEntries.filter { it.model.id == legacyModelId }.singleOrNull()?.id
            } else if (useDefault) {
                config.modelGroups.find { it.id == config.defaultPrimaryGroupId }?.memberEntryIds?.firstOrNull()
            } else null
        }
        val entry = config.modelEntries.find { it.id == reference } ?: return false
        return entry.providerInstanceId == SenkoApiClient.INSTANCE_ID &&
            config.instances.any { it.id == entry.providerInstanceId && it.isEnabled }
    }
}
