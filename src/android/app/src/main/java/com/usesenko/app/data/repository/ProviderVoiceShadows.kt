package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*

/** One catalog snapshot supplies both the visible rows and their folding hint. */
internal object ProviderVoiceShadows {
    fun key(baseURL: String?): String =
        baseURL.orEmpty().trim().lowercase().trimEnd('/').removeSuffix("/v1").trimEnd('/')

    private class Catalog {
        val inputs = mutableListOf<ModelEntry>()
        val outputs = mutableListOf<ModelEntry>()
        var modified = Long.MIN_VALUE
        val hasVoice get() = inputs.isNotEmpty() || outputs.isNotEmpty()
    }

    fun project(
        config: ProviderConfig,
        disabled: (String) -> Boolean,
        supported: (ProviderInstance) -> Boolean,
    ): ProviderRepository.VoiceShadowProjection {
        val instances = config.instances.toList()
        val catalogs = mutableMapOf<String, Catalog>()
        for (entry in config.modelEntries) {
            val catalog = catalogs.getOrPut(entry.providerInstanceId) { Catalog() }
            val model = entry.model
            if (model.hasAudioInput) catalog.inputs += entry
            if (model.hasAudioOutput) catalog.outputs += entry
            catalog.modified = maxOf(catalog.modified, entry.userModifiedAt ?: Long.MIN_VALUE)
        }
        val order = compareByDescending<ProviderInstance> { catalogs.getValue(it.id).modified }
            .thenBy { it.createdAt }.thenBy { it.id }
        val representatives = linkedMapOf<String, ProviderInstance>()
        var folded = false
        for (instance in instances) {
            if (!instance.isEnabled || catalogs[instance.id]?.hasVoice != true ||
                disabled(instance.id) || !supported(instance)) continue
            val group = key(instance.customBaseURL).ifEmpty { "id:${instance.id}" }
            val previous = representatives[group]
            if (previous == null) representatives[group] = instance
            else {
                folded = true
                if (order.compare(instance, previous) < 0) representatives[group] = instance
            }
        }
        val rows = representatives.values.map { instance ->
            val catalog = catalogs.getValue(instance.id)
            ProviderRepository.ShadowVoiceProvider(instance.id, instance.label, catalog.inputs, catalog.outputs)
        }.sortedWith(compareBy({ it.displayName }, { it.instanceId }))
        return ProviderRepository.VoiceShadowProjection(rows, folded)
    }
}
