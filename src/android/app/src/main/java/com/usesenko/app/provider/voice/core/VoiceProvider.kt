package com.usesenko.app.provider.voice

import android.util.Base64
import android.util.Log
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.FailureText
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Locale
import java.util.concurrent.TimeUnit

open class VoiceProvider(val providerId: String, val baseURL: String, val apiKey: String? = null) {
    companion object {
        val httpClient: OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(30, TimeUnit.SECONDS)
            // Two minutes of silence either way end a request. No overall limit on purpose: a five-minute dictation
            // (about 9.6 MB) uploading on a slow link, or a long reply streamed as speech, is progress, not a stall.
            .readTimeout(120, TimeUnit.SECONDS)
            .writeTimeout(120, TimeUnit.SECONDS)
            .addNetworkInterceptor(com.usesenko.app.network.CredentialRedirects.Guard)
            .build()

        fun iso6391(tag: String?): String? = tag?.trim()?.lowercase(Locale.ROOT)
            ?.substringBefore('-')?.substringBefore('_')?.takeIf { it.isNotEmpty() }

        fun wrapPcm16InWav(pcm: ByteArray, sampleRate: Int): ByteArray = ByteBuffer.allocate(44 + pcm.size)
            .order(ByteOrder.LITTLE_ENDIAN)
            .put("RIFF".toByteArray()).putInt(36 + pcm.size).put("WAVEfmt ".toByteArray())
            .putInt(16).putShort(1).putShort(1).putInt(sampleRate).putInt(sampleRate * 2)
            .putShort(2).putShort(16).put("data".toByteArray()).putInt(pcm.size).put(pcm).array()
    }

    internal val voiceResponses = VoiceResponseDecoder({ Base64.decode(it, Base64.DEFAULT) }, ::wrapPcm16InWav)

    open val supportsVoiceInput: Boolean get() = true
    open val supportsVoiceOutput: Boolean get() = true
    open fun voiceInputEndpointPath(): String = "/v1/audio/transcriptions"
    open fun voiceOutputEndpointPath(): String = "/v1/audio/speech"
    open fun defaultVoiceInputModel(): String = "whisper-1"
    open fun defaultVoiceOutputModel(): String = "tts-1"
    open fun defaultVoiceOutputVoice(): String = "alloy"
    open fun effectiveBaseURL(): String = baseURL.trimEnd('/')

    fun composedUrlString(path: String): String {
        val base = effectiveBaseURL()
        return base + if (base.endsWith("/v1") && path.startsWith("/v1/")) path.removePrefix("/v1") else path
    }

    open fun applyVoiceAuth(builder: Request.Builder) {
        if (!apiKey.isNullOrEmpty()) builder.header("Authorization", "Bearer $apiKey")
    }

    open fun buildVoiceInputRequest(request: VoiceInputRequest): Request {
        val body = MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("file", "voice.wav", request.audioData.toRequestBody("audio/wav".toMediaType()))
            .addFormDataPart("model", request.model ?: defaultVoiceInputModel())
        iso6391(request.language)?.let { body.addFormDataPart("language", it) }
        body.addFormDataPart("response_format", request.responseFormat.wireValue)
        request.prompt?.let { body.addFormDataPart("prompt", it) }
        return Request.Builder().url(composedUrlString(voiceInputEndpointPath())).post(body.build())
            .also(::applyVoiceAuth).build()
    }

    open fun buildVoiceOutputRequest(request: VoiceOutputRequest): Request {
        val body = JSONObject().put("model", request.model ?: defaultVoiceOutputModel())
            .put("input", request.input).put("voice", request.voice ?: defaultVoiceOutputVoice())
            .put("response_format", request.responseFormat.wireValue)
        request.speed?.let { body.put("speed", it) }
        return Request.Builder().url(composedUrlString(voiceOutputEndpointPath()))
            .post(body.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .also(::applyVoiceAuth).build()
    }

    open fun parseVoiceInputResponse(data: ByteArray, request: VoiceInputRequest): VoiceInputResponse {
        val text = data.toString(Charsets.UTF_8)
        val json = runCatching { JSONObject(text) }.getOrNull()
        val transcript = runCatching { json?.getString("text") }.getOrNull()
        if (json != null && transcript != null) return VoiceInputResponse(
            transcript, json.optString("language", null),
            if (json.has("duration")) json.optDouble("duration") else null,
        )
        if (text.isEmpty()) throw VoiceProviderException.Parse("Empty or undecodable ASR response")
        return VoiceInputResponse(text)
    }

    suspend open fun transcribe(request: VoiceInputRequest): VoiceInputResponse {
        request.resolvedModel?.let { model ->
            if (usesChatBasedASR(model)) {
                Log.i("VoiceProvider", "Using chat-based ASR for ${model.displayName}")
                return transcribeChatBased(request)
            }
        }
        if (!supportsVoiceInput) throw VoiceProviderException.Unsupported("${javaClass.simpleName} does not support voice input")
        return parseVoiceInputResponse(executeRequest(buildVoiceInputRequest(request)), request)
    }

    suspend open fun synthesize(request: VoiceOutputRequest): ByteArray {
        if (!supportsVoiceOutput) throw VoiceProviderException.Unsupported("${javaClass.simpleName} does not support voice output")
        return executeRequest(buildVoiceOutputRequest(request))
    }

    suspend fun executeRequest(request: Request): ByteArray = withContext(Dispatchers.IO) {
        httpClient.newCall(request).execute().use { response ->
            when {
                response.code == 401 || response.code == 403 -> {
                    Log.e("VoiceProvider", "Voice auth failed: HTTP ${response.code}")
                    throw VoiceProviderException.Auth()
                }
                !response.isSuccessful -> {
                    Log.e("VoiceProvider", "Voice request failed: HTTP ${response.code}")
                    throw VoiceProviderException.Http(response.code, FailureText.read(response).toByteArray(), response.header("Content-Type"))
                }
                else -> response.body?.bytes() ?: byteArrayOf()
            }
        }
    }

    open fun usesChatBasedASR(model: LLMModel): Boolean {
        val id = model.id.lowercase(Locale.ROOT)
        return "omni" in id || ("audio" in id && ("gpt" in id || "qwen" in id))
    }

    suspend open fun transcribeChatBased(request: VoiceInputRequest): VoiceInputResponse {
        val instruction = "You are a speech-to-text transcription engine. Output ONLY the exact verbatim transcription of the audio. No commentary, no punctuation corrections, no translations, no markdown, no extra text. If the audio is empty or unintelligible, output an empty string. Language hint: ${iso6391(request.language) ?: "auto"}."
        val audio = JSONObject().put("type", "input_audio").put("input_audio", JSONObject()
            .put("data", Base64.encodeToString(request.audioData, Base64.NO_WRAP)).put("format", "wav"))
        val messages = JSONArray().put(JSONObject().put("role", "system").put("content", instruction))
            .put(JSONObject().put("role", "user").put("content", JSONArray().put(audio)))
        val body = JSONObject().put("model", request.model ?: "gpt-4o-mini-audio-preview")
            .put("messages", messages).put("max_tokens", 4096).put("temperature", 0)
        val call = Request.Builder().url(composedUrlString("/v1/chat/completions"))
            .post(body.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .also(::applyVoiceAuth).build()
        val bytes = executeRequest(call)
        val result = runCatching { JSONObject(bytes.toString(Charsets.UTF_8)) }.getOrNull()
            ?: throw VoiceProviderException.Parse("Undecodable chat ASR response")
        val content = result.optJSONArray("choices")?.optJSONObject(0)?.optJSONObject("message")?.optString("content") ?: ""
        return VoiceInputResponse(content.trim())
    }
}
