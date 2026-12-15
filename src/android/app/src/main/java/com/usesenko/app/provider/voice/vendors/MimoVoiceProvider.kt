package com.usesenko.app.provider.voice

import android.util.Base64
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject

class MimoVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    companion object {
        private val apiModels = setOf("mimo-v2.5-tts", "mimo-v2.5-tts-voicedesign", "mimo-v2.5-tts-voiceclone")
    }
    override fun defaultVoiceInputModel() = "mimo-v2.5-asr"
    override fun defaultVoiceOutputModel() = "mimo-v2.5-tts"
    override fun defaultVoiceOutputVoice() = "mimo_default"

    override suspend fun transcribe(request: VoiceInputRequest): VoiceInputResponse {
        val audio = JSONObject().put("type", "input_audio").put("input_audio", JSONObject()
            .put("data", Base64.encodeToString(request.audioData, Base64.NO_WRAP)).put("format", "wav"))
        val payload = JSONObject().put("model", request.model ?: defaultVoiceInputModel())
            .put("messages", JSONArray().put(JSONObject().put("role", "user").put("content", JSONArray().put(audio))))
            .put("asr_options", JSONObject().put("language", iso6391(request.language) ?: "auto"))
        return voiceResponses.mimoText(executeRequest(chatRequest(payload)))
    }

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray {
        // A real model id is sent as the model; anything else is a voice for the default model.
        val selected = request.model ?: defaultVoiceOutputModel()
        val model = if (selected in apiModels) selected else defaultVoiceOutputModel()
        val voice = if (selected in apiModels) request.voice else selected
        val audio = JSONObject().put("format", "wav")
        if (voice != null && model != "mimo-v2.5-tts-voicedesign") audio.put("voice", voice)
        val payload = JSONObject().put("model", model)
            .put("messages", JSONArray().put(JSONObject().put("role", "user").put("content", ""))
                .put(JSONObject().put("role", "assistant").put("content", request.input)))
            .put("audio", audio)
        return voiceResponses.mimoAudio(executeRequest(chatRequest(payload)))
    }

    private fun chatRequest(payload: JSONObject): Request = Request.Builder()
        .url(composedUrlString("/v1/chat/completions"))
        .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
        .also(::applyVoiceAuth).build()
}
