package com.usesenko.app.provider.voice

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.FailureText

/** Each recording request has its own identity, including copies with the same payload. */
data class VoiceInputRequest(
    val audioData: ByteArray,
    val model: String? = null,
    val language: String? = null,
    val responseFormat: VoiceInputFormat = VoiceInputFormat.JSON,
    val prompt: String? = null,
    val resolvedModel: LLMModel? = null,
) {
    override fun equals(other: Any?): Boolean = this === other
    override fun hashCode(): Int = System.identityHashCode(this)
}

enum class VoiceInputFormat(val wireValue: String) {
    JSON("json"), TEXT("text"), SRT("srt"), VTT("vtt"),
}

data class VoiceInputResponse(val text: String, val language: String? = null, val durationSeconds: Double? = null)

data class VoiceOutputRequest(
    val input: String,
    val model: String? = null,
    val voice: String? = null,
    val speed: Float? = null,
    val responseFormat: VoiceOutputFormat = VoiceOutputFormat.MP3,
)

enum class VoiceOutputFormat(val wireValue: String) {
    MP3("mp3"), OPUS("opus"), WAV("wav"), AAC("aac"),
}

sealed class VoiceProviderException(message: String) : Exception(message) {
    class Unsupported(detail: String) : VoiceProviderException("Unsupported: $detail")
    class Http(val code: Int, val body: ByteArray?, contentType: String? = null) : VoiceProviderException(
        "Request failed (HTTP $code)" + (serverMessage(body, contentType)?.let { ": $it" } ?: if (code == 404) " — check the provider's Base URL and model name" else ""),
    )
    class Parse(detail: String) : VoiceProviderException("Parse failed: $detail")
    class Auth : VoiceProviderException("Authentication failed, please check the API key")

    companion object {
        /**
         * The vendor's own error message ([FailureText.Shape.SPEECH]), masked and cut; null for any
         * other answer, which is never shown: a proxy page or a stack trace says nothing to the user.
         */
        fun serverMessage(body: ByteArray?, contentType: String? = null): String? {
            val text = body?.let { String(it, 0, minOf(it.size, FailureText.KEPT), Charsets.UTF_8) } ?: return null
            return FailureText.message(text, FailureText.Shape.SPEECH) ?: FailureText.plainLine(text, contentType)
        }
    }
}
