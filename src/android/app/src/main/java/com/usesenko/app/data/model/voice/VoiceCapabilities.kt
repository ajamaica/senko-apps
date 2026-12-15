package com.usesenko.app.data.model

object SystemVoiceIds {
    const val BUILTIN_PROVIDER_ID = "__builtin_system_speech__"
    const val SYSTEM_ASR_ONLINE = "system-asr-online"
    const val SYSTEM_ASR_OFFLINE = "system-asr-offline"
    const val SYSTEM_TTS = "system-tts"
}

/** Name fragments that mark a model as dedicated to speech recognition or synthesis. */
object VoiceModelNameHints {
    val recognition = listOf(
        "whisper", "transcrib", "speech-to-text", "speech2text",
        "asr-", "-asr", "asr_", "_asr", "stt-", "-stt", "stt_", "_stt",
        "voice-input", "voice_input",
    )
    val synthesis = listOf("tts", "text-to-speech", "text2speech", "audio-gen", "voice-output", "voice_output")

    fun modalitiesFor(text: String): Pair<List<String>, List<String>>? = when {
        recognition.any { it in text } -> listOf("audio") to listOf("text")
        synthesis.any { it in text } -> listOf("text") to listOf("audio")
        else -> null
    }
}

val LLMModel.hasAudioInput: Boolean get() = inputModalities.orEmpty().any { it.normalizeModalityName() == "audio" }
val LLMModel.hasAudioOutput: Boolean get() = outputModalities.orEmpty().any { it.normalizeModalityName() == "audio" }
val LLMModel.hasImageInput: Boolean get() = inputModalities.orEmpty().any { it.normalizeModalityName() == "image" }
val LLMModel.hasVoiceModality: Boolean get() = hasAudioInput || hasAudioOutput
val LLMModel.isVoiceTemplateSeedShape: Boolean get() =
    (hasAudioInput && inputModalities.orEmpty().all { it.normalizeModalityName() == "audio" } && outputModalities.isNullOrEmpty()) ||
    (hasAudioOutput && outputModalities.orEmpty().all { it.normalizeModalityName() == "audio" } && inputModalities.isNullOrEmpty())

fun LLMModel.withInferredVoiceModality(): LLMModel {
    if (inputModalities != null || outputModalities != null) return this
    val inferred = VoiceModelNameHints.modalitiesFor("$id $displayName".lowercase()) ?: return this
    return copy(inputModalities = inferred.first, outputModalities = inferred.second)
}
