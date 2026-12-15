package com.usesenko.app.provider.voice

import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** Shared PCM assembly; undecodable frames contribute no bytes. */
private class VoiceAudioBuffer(private val decode: (String) -> ByteArray) {
    private val output = ByteArrayOutputStream()

    fun append(encoded: String) {
        if (encoded.isNotEmpty()) {
            runCatching { decode(encoded) }.getOrNull()?.let(output::write)
        }
    }

    fun result(emptyMessage: String): Result<ByteArray> =
        if (output.size() == 0) Result.failure(VoiceProviderException.Parse(emptyMessage))
        else Result.success(output.toByteArray())
}

/** One OpenRouter response. The caller stops reading when acceptLine returns false. */
internal class OpenRouterAudioStream(decode: (String) -> ByteArray) {
    private val audio = VoiceAudioBuffer(decode)
    private val transcriptPreview = StringBuilder(80)
    var transcriptLength = 0
        private set

    fun acceptLine(line: String): Boolean {
        if (!line.startsWith("data:")) return true
        val payload = line.substring(5).trim()
        if (payload == "[DONE]") return false
        val choices = runCatching { JSONObject(payload) }.getOrNull()?.optJSONArray("choices")
            ?: return true
        for (index in 0 until choices.length()) {
            val delta = choices.optJSONObject(index)?.optJSONObject("delta")?.optJSONObject("audio")
                ?: continue
            audio.append(delta.optString("data"))
            val transcript = delta.optString("transcript")
            transcriptLength += transcript.length
            if (transcriptPreview.length < 80) {
                transcriptPreview.append(transcript.take(80 - transcriptPreview.length))
            }
        }
        return true
    }

    fun finish(model: String): ByteArray {
        val detail = if (transcriptPreview.isEmpty()) "" else " (transcript: $transcriptPreview)"
        return audio.result("OpenRouter returned no audio data for $model$detail").getOrThrow()
    }
}

/** Xunfei's wire events; the provider owns socket closure and continuation completion. */
internal class XunfeiAudioStream(decode: (String) -> ByteArray) {
    sealed interface Update {
        data object More : Update
        data object Complete : Update
        data class Rejected(val message: String) : Update
    }

    private val audio = VoiceAudioBuffer(decode)

    fun accept(text: String): Update {
        val frame = runCatching { JSONObject(text) }.getOrNull() ?: return Update.More
        val code = frame.optInt("code", 0)
        if (code != 0) return Update.Rejected("Xunfei TTS error code $code: ${frame.optString("message")}")
        val data = frame.optJSONObject("data") ?: return Update.More
        audio.append(data.optString("audio"))
        return if (data.optInt("status", 0) == 2) Update.Complete else Update.More
    }

    fun finish(): Result<ByteArray> = audio.result("Xunfei TTS empty audio")
}
