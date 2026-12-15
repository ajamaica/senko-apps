package com.usesenko.app.data.repository

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelOverrides
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import org.json.JSONArray
import org.json.JSONObject

/** The share-file format, independent of repository persistence and credential storage. */
internal object ProviderShareCodec {
    fun encode(instance: ProviderInstance, entries: List<ModelEntry>): JSONObject =
        JSONObject().apply {
            put("providerType", instance.providerType.name)
            put("label", instance.label)
            put("credentialType", instance.credentialType.name)
            put("models", JSONArray(entries.map(::encodeEntry)))
            put("customBaseURL", instance.customBaseURL)
            if (!instance.appendV1Suffix) put("appendV1Suffix", false)
            if (instance.useResponsesAPI) put("useResponsesAPI", true)
            instance.customUserAgent?.takeUnless(String::isBlank)?.let { put("customUserAgent", it) }
        }

    fun decode(text: String): Import? {
        val source = try { JSONObject(text) } catch (_: Exception) { return null }
        val type = try { ProviderType.valueOf(source.optString("providerType", "")) }
        catch (_: Exception) { return null }
        val label = source.nonempty("label") ?: return null
        return Import(source, type, label)
    }

    class Import internal constructor(
        private val source: JSONObject,
        private val type: ProviderType,
        private val label: String,
    ) {
        fun instance(id: String, occupiedLabels: Set<String>): ProviderInstance {
            val availableLabel = if (label !in occupiedLabels) label else
                generateSequence(2) { it + 1 }.map { "$label ($it)" }.first { it !in occupiedLabels }
            val credential = try {
                ProviderCredential.valueOf(source.optString("credentialType", "apiKey"))
            } catch (_: Exception) { ProviderCredential.apiKey }
            return ProviderInstance(
                id = id,
                label = availableLabel,
                providerType = type,
                credentialType = credential,
                customBaseURL = source.nonempty("customBaseURL"),
                appendV1Suffix = source.optBoolean("appendV1Suffix", true),
                useResponsesAPI = source.optBoolean("useResponsesAPI", false),
                customUserAgent = source.nonempty("customUserAgent"),
            )
        }

        /** Decode on demand so storage side effects keep their existing order. */
        fun secret(key: String, decodeBase64: (String) -> String): String? {
            val value = source.nonempty(key) ?: return null
            return try { decodeBase64(value) } catch (_: Exception) { value }
        }

        /** Null retains defaults; a nonempty wire array replaces them, even if every ID is empty. */
        fun models(instance: ProviderInstance): List<ModelEntry>? {
            val array = source.optJSONArray("models")?.takeIf { it.length() > 0 } ?: return null
            return (0 until array.length()).mapNotNull { index ->
                decodeEntry(array.getJSONObject(index), instance)
            }
        }
    }

    private fun encodeEntry(entry: ModelEntry): JSONObject = JSONObject().apply {
        val base = entry.baseModel
        put("modelId", base.id)
        put("displayName", base.displayName)
        put("isHidden", entry.isHidden)
        if (entry.isCustom) put("isCustom", true)
        put("interleavedReasoningField", base.interleavedReasoningField)
        capabilities(base.contextWindow, base.maxOutputTokens, base.supportsReasoning,
            base.inputModalities, base.outputModalities)
        val override = entry.overrides
        if (!override.isEmpty) {
            put("overrides", JSONObject().apply {
                put("displayName", override.displayName)
                capabilities(override.contextWindow, override.maxOutputTokens, override.supportsReasoning,
                    override.inputModalities, override.outputModalities)
            })
        }
    }

    private fun JSONObject.capabilities(
        context: Int?, output: Int?, reasoning: Boolean?, inputs: List<String>?, outputs: List<String>?,
    ) {
        put("contextWindow", context)
        put("maxOutputTokens", output)
        put("supportsReasoning", reasoning)
        inputs?.let { put("inputModalities", JSONArray(it)) }
        outputs?.let { put("outputModalities", JSONArray(it)) }
        val bits = encodeModalities(inputs, inputBits) or encodeModalities(outputs, outputBits)
        if (bits != 0) put("modalityOverride", bits)
    }

    private fun decodeEntry(source: JSONObject, instance: ProviderInstance): ModelEntry? {
        val id = source.nonempty("modelId") ?: return null
        val (inputs, outputs) = source.modalities()
        val base = LLMModel(
            id = id,
            displayName = source.optString("displayName", id),
            provider = instance.providerType.displayName,
            contextWindow = source.positive("contextWindow"),
            maxOutputTokens = source.positive("maxOutputTokens"),
            supportsReasoning = source.optionalBoolean("supportsReasoning"),
            interleavedReasoningField = source.nonempty("interleavedReasoningField"),
            inputModalities = inputs,
            outputModalities = outputs,
        )
        val override = source.optJSONObject("overrides")?.let { obj ->
            val (input, output) = obj.modalities()
            ModelOverrides(
                displayName = obj.nonempty("displayName"),
                maxOutputTokens = obj.positive("maxOutputTokens"),
                contextWindow = obj.positive("contextWindow"),
                supportsReasoning = obj.optionalBoolean("supportsReasoning"),
                inputModalities = input,
                outputModalities = output,
            )
        } ?: ModelOverrides()
        return ModelEntry(
            providerInstanceId = instance.id,
            baseModel = base,
            overrides = override,
            isCustom = source.optBoolean("isCustom", false),
            isHidden = source.optBoolean("isHidden", false),
        )
    }

    // iOS ModelModality raw values. Order also defines the decoded list order.
    private val inputBits = linkedMapOf("text" to 1, "image" to 4, "pdf" to 8, "audio" to 16, "video" to 32)
    private val outputBits = linkedMapOf("text" to 2, "image" to 64, "audio" to 128, "video" to 256)

    private fun encodeModalities(values: List<String>?, layout: Map<String, Int>): Int =
        values.orEmpty().fold(0) { bits, value -> bits or (layout[value.lowercase()] ?: 0) }

    private fun JSONObject.modalities(): Pair<List<String>?, List<String>?> {
        fun native(key: String): List<String>? = optJSONArray(key)?.let { array ->
            (0 until array.length()).map { array.optString(it) }.filter(String::isNotEmpty)
                .takeIf { it.isNotEmpty() }
        }
        val inputs = native("inputModalities")
        val outputs = native("outputModalities")
        // Compatibility: only a nonempty native list suppresses the bitfield fallback.
        if (inputs != null || outputs != null) return inputs to outputs
        val bits = optInt("modalityOverride", 0)
        fun read(layout: Map<String, Int>) =
            layout.filterValues { bits and it != 0 }.keys.toList().takeIf { it.isNotEmpty() }
        return read(inputBits) to read(outputBits)
    }

    private fun JSONObject.nonempty(key: String): String? = optString(key, "").ifEmpty { null }
    private fun JSONObject.positive(key: String): Int? = optInt(key).takeIf { it > 0 }
    private fun JSONObject.optionalBoolean(key: String): Boolean? = if (has(key)) optBoolean(key) else null
}
