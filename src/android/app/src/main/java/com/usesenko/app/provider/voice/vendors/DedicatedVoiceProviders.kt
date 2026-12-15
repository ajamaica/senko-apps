package com.usesenko.app.provider.voice

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject

class ElevenLabsVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    companion object {}
    override val supportsVoiceInput: Boolean get() = false

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray {
        // The catalogue exposes voice IDs through the model selection field.
        val voice = request.model?.takeIf { it.isNotEmpty() }
            ?: request.voice?.takeIf { it.isNotEmpty() } ?: "21m00Tcm4TlvDq8ikWAM"
        val payload = JSONObject().put("text", request.input).put("model_id", "eleven_multilingual_v2")
            .put("voice_settings", JSONObject().put("stability", 0.5).put("similarity_boost", 0.75))
        val call = Request.Builder().url(composedUrlString("/v1/text-to-speech/$voice"))
            .header("xi-api-key", apiKey ?: "").header("Accept", "audio/mpeg")
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType())).build()
        return executeRequest(call)
    }
}

class DeepgramVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    companion object {}

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray {
        val model = request.model?.takeIf { it.isNotEmpty() } ?: "aura-asteria-en"
        val call = Request.Builder().url(composedUrlString("/v1/speak?model=$model"))
            .header("Authorization", "Token ${apiKey ?: ""}")
            .post(JSONObject().put("text", request.input).toString()
                .toRequestBody("application/json; charset=utf-8".toMediaType())).build()
        return executeRequest(call)
    }

    override fun buildVoiceInputRequest(request: VoiceInputRequest): Request {
        val model = request.model?.takeIf { it.isNotEmpty() } ?: "nova-2"
        val language = request.language?.takeIf { it.isNotEmpty() }?.let { "&language=$it" } ?: ""
        return Request.Builder().url(composedUrlString("/v1/listen?model=$model&smart_format=true$language"))
            .header("Authorization", "Token ${apiKey ?: ""}")
            .post(request.audioData.toRequestBody("audio/wav".toMediaType())).build()
    }

    override fun parseVoiceInputResponse(data: ByteArray, request: VoiceInputRequest): VoiceInputResponse =
        voiceResponses.deepgramText(data, request.language)
}
