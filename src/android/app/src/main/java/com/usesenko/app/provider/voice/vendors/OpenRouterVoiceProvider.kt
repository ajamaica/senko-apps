package com.usesenko.app.provider.voice

import android.util.Base64
import android.util.Log
import com.usesenko.app.data.model.LLMModel
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

class OpenRouterVoiceProvider(providerId: String, baseURL: String, apiKey: String?) : VoiceProvider(providerId, baseURL, apiKey) {
    companion object {
        private val voices = setOf("alloy", "echo", "fable", "onyx", "nova", "shimmer", "ash", "ballad", "coral", "sage", "verse", "marin", "cedar")

        fun isDedicatedTranscriptionModel(modelId: String): Boolean = modelId.lowercase(Locale.ROOT)
            .let { "whisper" in it || "transcribe" in it || "deepgram/" in it }
    }

    override fun usesChatBasedASR(model: LLMModel): Boolean = !isDedicatedTranscriptionModel(model.id)

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray {
        val model = request.model ?: defaultVoiceOutputModel()
        val normalized = model.lowercase(Locale.ROOT)
        if (!("gpt" in normalized && "audio" in normalized)) return super.synthesize(request)
        val selected = request.voice?.lowercase(Locale.ROOT)
        val voice = selected?.takeIf { it in voices } ?: "alloy"
        if (!request.voice.isNullOrEmpty() && selected !in voices) {
            // What was configured is the user's own text: only its length is logged.
            Log.i("VoiceProvider", "OpenRouter chat-audio: ignoring a non-voice value (${request.voice.orEmpty().length} chars), using alloy")
        }
        val payload = JSONObject().put("model", model)
            .put("modalities", JSONArray().put("text").put("audio"))
            .put("audio", JSONObject().put("voice", voice).put("format", "pcm16")).put("stream", true)
            .put("messages", JSONArray().put(JSONObject().put("role", "user").put("content", request.input)))
        val call = Request.Builder().url(composedUrlString("/v1/chat/completions"))
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType()))
            .also(::applyVoiceAuth).build()
        return withContext(Dispatchers.IO) {
            httpClient.newCall(call).execute().use { response ->
                if (!response.isSuccessful) {
                    if (response.code == 401 || response.code == 403) {
                        Log.e("VoiceProvider", "OpenRouter voice authentication failed: HTTP ${response.code}")
                        throw VoiceProviderException.Auth()
                    }
                    val answer = com.usesenko.app.provider.FailureText.read(response)
                    Log.e("VoiceProvider", "OpenRouter chat-audio failed: HTTP ${response.code} bodyLen=${answer.length}")
                    throw VoiceProviderException.Http(response.code, answer.toByteArray(), response.header("Content-Type"))
                }
                val stream = OpenRouterAudioStream { Base64.decode(it, Base64.DEFAULT) }
                response.body?.source()?.let { source ->
                    while (true) {
                        val line = source.readUtf8Line() ?: break
                        if (!stream.acceptLine(line)) break
                    }
                }
                val pcm = stream.finish(model)
                Log.i("VoiceProvider", "OpenRouter chat-audio ok model=$model pcmBytes=${pcm.size} transcriptChars=${stream.transcriptLength}")
                wrapPcm16InWav(pcm, 24000)
            }
        }
    }
}
