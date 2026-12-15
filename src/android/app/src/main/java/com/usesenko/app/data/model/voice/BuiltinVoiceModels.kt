package com.usesenko.app.data.model

/** Stable entries used to select Android's built-in recognition and synthesis. */
object SystemVoiceEntries {
    private fun entry(id: String, name: String, recognition: Boolean): ModelEntry = ModelEntry(
        providerInstanceId = SystemVoiceIds.BUILTIN_PROVIDER_ID,
        baseModel = LLMModel(id, name, "system",
            inputModalities = if (recognition) listOf("audio") else null,
            outputModalities = if (recognition) null else listOf("audio")),
        isHidden = true,
        uuid = "${SystemVoiceIds.BUILTIN_PROVIDER_ID}/$id",
    )
    val asrOnline = entry(SystemVoiceIds.SYSTEM_ASR_ONLINE, "System Recognition (Online)", true)
    val asrOffline = entry(SystemVoiceIds.SYSTEM_ASR_OFFLINE, "System Recognition (Offline)", true)
    val tts = entry(SystemVoiceIds.SYSTEM_TTS, "System Voice (Auto)", false)
    val all: List<ModelEntry> = listOf(asrOnline, asrOffline, tts)
    fun resolve(memberId: String): ModelEntry? = all.firstOrNull { it.id == memberId }
    fun isSystemEntryId(id: String): Boolean = id.startsWith(SystemVoiceIds.BUILTIN_PROVIDER_ID)
    fun syntheticInstance(label: String = "System"): ProviderInstance = ProviderInstance(
        id = SystemVoiceIds.BUILTIN_PROVIDER_ID,
        label = label,
        providerType = ProviderType.openAI,
        credentialType = ProviderCredential.apiKey,
    )
}
