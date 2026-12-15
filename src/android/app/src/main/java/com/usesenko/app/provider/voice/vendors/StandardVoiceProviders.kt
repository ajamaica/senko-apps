package com.usesenko.app.provider.voice

class GroqVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    override val supportsVoiceOutput: Boolean get() = false
    override fun defaultVoiceInputModel() = "whisper-large-v3-turbo"
}

class AlibabaVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    override fun defaultVoiceInputModel() = "paraformer-realtime-v2"
    override fun defaultVoiceOutputModel() = "cosyvoice-v2"
    override fun defaultVoiceOutputVoice() = "longxiaochun"
}

class XAIVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    override fun voiceInputEndpointPath() = "/v1/stt"
    override fun defaultVoiceInputModel() = "grok-stt"
    override fun defaultVoiceOutputModel() = "grok-tts-1"
    override fun defaultVoiceOutputVoice() = "eve"
}
