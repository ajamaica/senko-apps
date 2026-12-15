package com.usesenko.app.provider.gemini

import com.usesenko.app.data.model.LLMMediaAttachment
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.provider.safeOptString
import org.json.JSONObject

/** Decodes the first candidate once, without transport or Android dependencies. */
internal class GeminiResultDecoder(
    private val decodeBase64: (String) -> ByteArray,
    private val logMedia: (String) -> Unit,
) {
    data class Result(
        val text: String,
        val thinking: String,
        val calls: List<Triple<String, JSONObject, String?>>,
        val finishReason: String?,
        val usage: LLMUsage?,
        val media: List<LLMMediaAttachment>,
    )

    fun decode(json: JSONObject, includeMedia: Boolean = false): Result {
        val candidate = json.optJSONArray("candidates")?.optJSONObject(0)
        val parts = candidate?.optJSONObject("content")?.optJSONArray("parts")
        val text = StringBuilder()
        val thinking = StringBuilder()
        val calls = mutableListOf<Triple<String, JSONObject, String?>>()
        val inline = mutableListOf<JSONObject>()
        for (index in 0 until (parts?.length() ?: 0)) {
            // Keep malformed parts fatal, as in the provider's original text projection.
            val part = parts!!.getJSONObject(index)
            val target = if (part.optBoolean("thought", false)) thinking else text
            target.append(part.safeOptString("text"))
            part.optJSONObject("functionCall")?.let { call ->
                val name = call.safeOptString("name")
                if (name.isNotEmpty()) {
                    calls += Triple(name, call.optJSONObject("args") ?: JSONObject(),
                        part.safeOptString("thoughtSignature").ifEmpty { null })
                }
            }
            if (includeMedia) part.optJSONObject("inlineData")?.let(inline::add)
        }
        val finish = candidate?.safeOptString("finishReason").orEmpty().ifEmpty { null }?.let {
            when (it) {
                "STOP" -> "end_turn"
                "MAX_TOKENS" -> "max_tokens"
                else -> it.lowercase()
            }
        }
        val usage = json.optJSONObject("usageMetadata")?.let {
            LLMUsage(it.optInt("promptTokenCount", 0), it.optInt("candidatesTokenCount", 0))
        }
        // Defer media callbacks until all parts have passed structural validation.
        return Result(text.toString(), thinking.toString(), calls, finish, usage, inline.mapNotNull(::media))
    }

    private fun media(inline: JSONObject): LLMMediaAttachment? {
        val mime = inline.safeOptString("mimeType")
        val encoded = inline.safeOptString("data")
        if (mime.isEmpty() || encoded.isEmpty()) return null
        val bytes = try {
            decodeBase64(encoded)
        } catch (error: Throwable) {
            logMedia("gemini inlineData base64 decode failed: ${error.message}")
            return null
        }
        val type = when {
            mime.startsWith("audio/") -> LLMMediaAttachment.MediaType.AUDIO
            mime.startsWith("video/") -> LLMMediaAttachment.MediaType.VIDEO
            else -> LLMMediaAttachment.MediaType.IMAGE
        }
        logMedia("gemini inlineData received: mime=$mime bytes=${bytes.size}")
        return LLMMediaAttachment(type, mime, bytes)
    }
}
