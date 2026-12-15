package com.usesenko.app.ui.components

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.data.model.hasAudioInput
import com.usesenko.app.data.model.hasAudioOutput
import com.usesenko.app.data.model.hasImageInput
import com.usesenko.app.data.model.normalizeModalities

/** Native picker scope; system choices retain their persisted selection IDs. */
enum class PickerModalityFilter {
    AUDIO_INPUT, AUDIO_OUTPUT, IMAGE_INPUT;

    fun matches(model: LLMModel): Boolean = when (this) {
        IMAGE_INPUT -> model.hasImageInput
        AUDIO_OUTPUT -> model.hasAudioOutput
        AUDIO_INPUT -> model.hasAudioInput
    }

    fun systemEntries(): List<ModelEntry> = when (this) {
        IMAGE_INPUT -> emptyList()
        AUDIO_OUTPUT -> listOf(SystemVoiceEntries.tts)
        AUDIO_INPUT -> listOf(SystemVoiceEntries.asrOnline, SystemVoiceEntries.asrOffline)
    }
}

internal data class ModelEntrySection(
    val provider: ProviderInstance,
    val choices: List<ModelEntry>,
    val collapsed: Boolean,
)

/** Project supplied choices once; repository eligibility remains the caller's job. */
internal fun modelEntrySections(
    providers: List<ProviderInstance>, choices: List<ModelEntry>, query: String,
    collapsed: Set<String>, modality: PickerModalityFilter?, excludedSystemIds: Set<String>,
    systemLabel: String,
): List<ModelEntrySection> {
    val searching = query.isNotBlank()
    val needle = query.lowercase()
    fun visible(entry: ModelEntry): Boolean {
        val model = entry.model
        return (!searching || sequenceOf(model.displayName, model.id).any { needle in it.lowercase() }) &&
            (modality?.matches(model) != false)
    }
    val catalog = choices.filter(::visible).groupBy { it.providerInstanceId }
    val result = mutableListOf<ModelEntrySection>()
    fun append(provider: ProviderInstance, entries: List<ModelEntry>) {
        if (entries.isNotEmpty()) result += ModelEntrySection(provider, entries,
            !searching && provider.id in collapsed)
    }
    val system = modality?.systemEntries().orEmpty().filter { it.id !in excludedSystemIds && visible(it) }
    if (system.isNotEmpty()) append(SystemVoiceEntries.syntheticInstance(systemLabel), system)
    for (provider in providers) {
        if (provider.isEnabled && !SystemVoiceEntries.isSystemEntryId(provider.id)) {
            append(provider, catalog[provider.id].orEmpty())
        }
    }
    return result
}

/** Public presentation contract shared by the other native model lists. */
fun modalityBadges(model: LLMModel): List<String> {
    val directions = listOf(model.inputModalities to "", model.outputModalities to "-out")
    val labels = listOf("image" to "img", "audio" to "audio", "video" to "video", "pdf" to "pdf")
    return directions.flatMap { (values, suffix) ->
        val normalized = values.normalizeModalities().orEmpty()
        labels.mapNotNull { (kind, label) ->
            if (kind in normalized && (kind != "pdf" || suffix.isEmpty())) label + suffix else null
        }
    }
}
