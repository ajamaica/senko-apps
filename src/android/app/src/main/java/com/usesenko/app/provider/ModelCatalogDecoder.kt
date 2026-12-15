package com.usesenko.app.provider

import com.usesenko.app.provider.ModelsDevApi.ModelDevEntry
import com.usesenko.app.provider.ModelsDevApi.ProviderEntry
import org.json.JSONArray
import org.json.JSONObject

/** Catalog JSON compatibility lives here, independently of network and cache state. */
internal object ModelCatalogDecoder {
    fun decode(text: String): Map<String, ProviderEntry>? = try {
        JSONObject(text).objects().associate { (id, provider) ->
            val models = provider.optJSONObject("models")?.objects().orEmpty().associate { (key, model) ->
                key to decodeModel(key, model)
            }
            id to ProviderEntry(id, provider.text("name"), provider.text("api"), models)
        }.takeIf { it.isNotEmpty() }
    } catch (_: Exception) {
        null
    }

    private fun decodeModel(id: String, model: JSONObject): ModelDevEntry {
        val limits = model.optJSONObject("limit")
        val modalities = model.optJSONObject("modalities")
        val options = model.optJSONArray("reasoning_options")
        // The first effort entry with an array wins, including an empty array.
        // Missing/malformed arrays are skipped; an absent declaration stays unknown.
        val effort = options?.let { array ->
            (0 until array.length()).asSequence()
                .mapNotNull(array::optJSONObject)
                .filter { it.optString("type") == "effort" }
                .mapNotNull { it.optJSONArray("values") }
                .firstOrNull()?.strings()?.map(String::lowercase)
        }
        val interleaved = when (val value = model.opt("interleaved")) {
            is JSONObject -> value.text("field")
            true -> "reasoning_content"
            else -> null
        }
        return ModelDevEntry(
            id = id,
            name = model.text("name"),
            family = model.text("family"),
            contextWindow = limits?.positiveInt("context"),
            maxOutputTokens = limits?.positiveInt("output"),
            reasoning = if (model.has("reasoning")) model.optBoolean("reasoning") else null,
            interleavedField = interleaved,
            inputModalities = modalities?.optJSONArray("input")?.strings(),
            outputModalities = modalities?.optJSONArray("output")?.strings(),
            reasoningEffortValues = effort,
            declaresNoEffortTiers = options != null && effort == null,
            releaseDate = model.text("release_date"),
            outputCost = model.optJSONObject("cost")?.optDouble("output", Double.NaN)?.takeUnless(Double::isNaN),
        )
    }

    private fun JSONObject.objects(): Sequence<Pair<String, JSONObject>> =
        keys().asSequence().mapNotNull { key -> optJSONObject(key)?.let { key to it } }

    private fun JSONObject.text(key: String): String? = optString(key, "").takeIf(String::isNotEmpty)
    private fun JSONObject.positiveInt(key: String): Int? = optInt(key, 0).takeIf { it > 0 }
    private fun JSONArray.strings(): List<String>? =
        (0 until length()).mapNotNull { optString(it, "").takeIf(String::isNotEmpty) }.takeIf { it.isNotEmpty() }
}
