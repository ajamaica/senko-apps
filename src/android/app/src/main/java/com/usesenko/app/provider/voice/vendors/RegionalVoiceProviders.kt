package com.usesenko.app.provider.voice

import android.util.Base64
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONObject
import java.util.UUID

class MiniMaxVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    override val supportsVoiceInput: Boolean get() = false
    // Speech lives at the host root, not under the /anthropic chat path users set up for chat.
    override fun effectiveBaseURL(): String =
        baseURL.trimEnd('/').removeSuffix("/v1").removeSuffix("/anthropic").trimEnd('/')
    override fun voiceOutputEndpointPath() = "/v1/t2a_v2"
    override fun defaultVoiceOutputModel() = "speech-2.8-hd"
    override fun defaultVoiceOutputVoice() = "female-shaonv"

    override fun buildVoiceOutputRequest(request: VoiceOutputRequest): Request {
        val voice = JSONObject().put("voice_id", request.voice?.takeUnless { it == request.model } ?: defaultVoiceOutputVoice())
            .put("speed", ((request.speed ?: 1f) * 100).toInt()).put("vol", 100).put("pitch", 0)
        val audio = JSONObject().put("sample_rate", 32000).put("bitrate", 128000)
            .put("format", request.responseFormat.wireValue)
        val payload = JSONObject().put("model", request.model ?: defaultVoiceOutputModel())
            .put("text", request.input).put("stream", false).put("voice_setting", voice).put("audio_setting", audio)
        return Request.Builder().url(composedUrlString(voiceOutputEndpointPath()))
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .also(::applyVoiceAuth).build()
    }

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray =
        voiceResponses.miniMax(executeRequest(buildVoiceOutputRequest(request)))
}

class DoubaoVoiceProvider(providerId: String, apiKey: String?) : VoiceProvider(providerId, "https://openspeech.bytedance.com", apiKey) {
    override fun applyVoiceAuth(builder: Request.Builder) {
        if (!apiKey.isNullOrEmpty()) builder.header("X-Api-Key", apiKey)
    }
    override fun voiceOutputEndpointPath() = "/api/v3/tts/unidirectional"
    override fun defaultVoiceInputModel() = "bigmodel"
    override fun defaultVoiceOutputModel() = "zh_female_cancan_uranus_bigtts"
    override fun defaultVoiceOutputVoice() = "zh_female_cancan_uranus_bigtts"
    override fun voiceInputEndpointPath() = "/api/v3/auc/bigmodel/recognize/flash"

    override fun buildVoiceOutputRequest(request: VoiceOutputRequest): Request {
        val selected = request.model ?: request.voice ?: defaultVoiceOutputVoice()
        val speaker = if (selected.startsWith("seed-tts-")) defaultVoiceOutputVoice() else selected
        val audio = JSONObject().put("format", if (request.responseFormat == VoiceOutputFormat.WAV) "wav" else "mp3")
            .put("sample_rate", 24000)
        val payload = JSONObject().put("req_params", JSONObject().put("text", request.input)
            .put("speaker", speaker).put("audio_params", audio))
        return Request.Builder().url(composedUrlString(voiceOutputEndpointPath()))
            .header("X-Api-Resource-Id", if ("_uranus_" in speaker || speaker.startsWith("saturn_")) "seed-tts-2.0" else "seed-tts-1.0")
            .header("Connection", "keep-alive")
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .also(::applyVoiceAuth).build()
    }

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray =
        voiceResponses.doubaoAudio(executeRequest(buildVoiceOutputRequest(request)))

    override fun buildVoiceInputRequest(request: VoiceInputRequest): Request {
        val payload = JSONObject().put("user", JSONObject().put("uid", "senko_user"))
            .put("audio", JSONObject().put("data", Base64.encodeToString(request.audioData, Base64.NO_WRAP)))
            .put("request", JSONObject().put("model_name", "bigmodel"))
        return Request.Builder().url(composedUrlString(voiceInputEndpointPath()))
            .header("X-Api-Resource-Id", "volc.bigasr.auc_turbo")
            .header("X-Api-Request-Id", UUID.randomUUID().toString()).header("X-Api-Sequence", "-1")
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .also(::applyVoiceAuth).build()
    }

    override fun parseVoiceInputResponse(data: ByteArray, request: VoiceInputRequest): VoiceInputResponse =
        voiceResponses.doubaoText(data, request.language)
}
