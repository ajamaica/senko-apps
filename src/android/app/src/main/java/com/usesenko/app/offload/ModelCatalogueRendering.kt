package com.usesenko.app.offload

import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.provider.ModelsDevApi
import org.json.JSONArray
import org.json.JSONObject

object ModelUseManager {
    const val IMAGE_ONLY_NOTE = "Generates or edits images only. It cannot describe, read, or analyse an image; any image_input is a reference for an edit."

    fun entryDict(entry: ModelEntry, instance: ProviderInstance?): JSONObject {
        val model = entry.model
        val enriched = ModelsDevApi.enrichModel(model)
        val input = enriched.inputModalities.orEmpty()
        val output = enriched.outputModalities.orEmpty()
        val modalities = JSONArray()
        if (input.isEmpty() && output.isEmpty()) {
            modalities.put("text_input").put("text_output")
        } else {
            for (kind in listOf("text", "image", "audio", "video")) {
                if (kind in input) modalities.put("${kind}_input")
                if (kind in output) modalities.put("${kind}_output")
            }
            if ("pdf" in input) modalities.put("pdf_input")
        }
        return JSONObject()
            .put("entry_id", entry.id)
            .put("model_id", model.id)
            .put("display_name", model.displayName)
            .put("provider", model.provider)
            .put("instance_label", instance?.label ?: "unknown")
            .put("provider_type", instance?.providerType?.displayName ?: "unknown")
            .put("modalities", modalities)
            .also { result -> enriched.contextWindow?.let { result.put("context_window", it) } }
            .also { if ("image" in output && "text" !in output) it.put("note", IMAGE_ONLY_NOTE) }
    }
}
