package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.ModelsDevApi.ModelDevEntry
import com.usesenko.app.provider.ModelsDevApi.ProviderEntry
import java.net.URL

/** Immutable lookup index for one loaded registry. Replaced together with the registry. */
internal class ModelCatalog(val registry: Map<String, ProviderEntry>) {
    private data class Endpoint(val order: Int, val provider: ProviderEntry)
    private val endpoints = LinkedHashMap<String, Endpoint>()
    private val hosts = LinkedHashMap<String, ProviderEntry>()

    init {
        registry.values.forEachIndexed { order, provider ->
            val api = provider.api ?: return@forEachIndexed
            if (api.isEmpty()) return@forEachIndexed
            endpoints.putIfAbsent(api.trimEnd('/'), Endpoint(order, provider))
            host(api)?.let { hosts.putIfAbsent(it, provider) }
        }
    }

    private val fallback = buildMap<String, ModelDevEntry> {
        for (provider in registry.toSortedMap().values) {
            for ((id, entry) in provider.models) {
                val previous = get(id)
                if (previous == null ||
                    (previous.reasoningEffortValues.isNullOrEmpty() && !entry.reasoningEffortValues.isNullOrEmpty())
                ) {
                    put(id, entry)
                }
            }
        }
    }

    fun enrich(model: LLMModel): LLMModel {
        val own = providerKeys[model.provider].orEmpty().firstNotNullOfOrNull { key ->
            registry[key]?.models?.get(model.id)
        }
        val entry = own ?: fallback[model.id] ?: return model
        return model.copy(
            contextWindow = entry.contextWindow ?: model.contextWindow,
            maxOutputTokens = entry.maxOutputTokens ?: model.maxOutputTokens,
            supportsReasoning = entry.reasoning ?: model.supportsReasoning,
            interleavedReasoningField = entry.interleavedField ?: model.interleavedReasoningField,
            inputModalities = entry.inputModalities ?: model.inputModalities,
            outputModalities = entry.outputModalities ?: model.outputModalities,
            reasoningEffortValues = entry.reasoningEffortValues ?: model.reasoningEffortValues,
            declaresNoEffortTiers = if (entry.declaresNoEffortTiers) true else model.declaresNoEffortTiers,
        )
    }

    fun modelsForBaseURL(url: String): List<LLMModel> {
        val base = url.trimEnd('/')
        val alternate = if (base.endsWith("/v1")) base.dropLast(3) else "$base/v1"
        // Both spellings have equal priority. Preserve the registry's first
        // match even when the alternate spelling appears before the exact one.
        val provider = listOfNotNull(endpoints[base], endpoints[alternate])
            .minByOrNull { it.order }?.provider ?: host(url)?.let(hosts::get)
            ?: return emptyList()
        return provider.models.values.filterNot {
            val family = it.family.orEmpty().lowercase()
            family.contains("embedding") || family.contains("moderation")
        }.map { entry ->
            LLMModel(
                id = entry.id,
                displayName = entry.name ?: entry.id,
                provider = provider.name ?: provider.id,
                contextWindow = entry.contextWindow,
                maxOutputTokens = entry.maxOutputTokens,
                supportsReasoning = entry.reasoning,
                interleavedReasoningField = entry.interleavedField,
                inputModalities = entry.inputModalities,
                outputModalities = entry.outputModalities,
                reasoningEffortValues = entry.reasoningEffortValues,
                declaresNoEffortTiers = true.takeIf { entry.declaresNoEffortTiers },
            )
        }
    }

    private companion object {
        fun host(url: String): String? = runCatching { URL(url.trimEnd('/')).host?.lowercase() }.getOrNull()

        // Catalogue providers searched, in order, for a transport's own model entry.
        val providerKeys: Map<String, List<String>> = mapOf(
            "Anthropic" to listOf("anthropic"),
            "Google" to listOf("google", "google-vertex"),
            "OpenAI" to listOf("openai"),
            "OpenRouter" to listOf("openrouter"),
        )
    }
}
