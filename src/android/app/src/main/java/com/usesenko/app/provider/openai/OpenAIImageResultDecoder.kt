package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMediaAttachment
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.provider.safeOptString
import org.json.JSONObject

/** Image result projection, independent of Android Base64 and HTTP resource ownership. */
internal object OpenAIImageResultDecoder {
    data class Download(val bytes: ByteArray?, val contentType: String?)

    fun decode(
        json: JSONObject,
        decodeBase64: (String) -> ByteArray,
        download: (String) -> Download,
        warn: (String) -> Unit,
    ): LLMResponse {
        val items = json.optJSONArray("data") ?: run {
            if (json.has("choices")) {
                throw LLMError.ProviderError("[404] /images/generations not supported (got chat completions response)")
            }
            return LLMResponse("", "end_turn", null)
        }
        val attachments = mutableListOf<LLMMediaAttachment>()
        val prompts = mutableListOf<String>()
        for (index in 0 until items.length()) {
            val item = items.optJSONObject(index) ?: continue
            val hint = item.safeOptString("mime_type", "").ifEmpty { null }
            val inline = item.safeOptString("b64_json", "")
            val payload = if (inline.isNotEmpty()) {
                try {
                    Download(decodeBase64(inline), null)
                } catch (error: IllegalArgumentException) {
                    warn("[ModelUseRoute] images/generations b64 decode failed: ${error.message}")
                    continue // Invalid inline data also discards this item's revised prompt.
                }
            } else {
                val url = item.safeOptString("url", "")
                if (url.isEmpty()) null else try {
                    download(url)
                } catch (error: Exception) {
                    warn("[ModelUseRoute] failed to download image from ${com.usesenko.app.util.SecretRedaction.address(url)}: ${error.javaClass.simpleName}: ${com.usesenko.app.util.SecretRedaction.errorAnswer(error.message.orEmpty(), 120)}")
                    null
                }
            }
            val bytes = payload?.bytes
            if (bytes != null && (inline.isNotEmpty() || bytes.isNotEmpty())) {
                attachments += LLMMediaAttachment(LLMMediaAttachment.MediaType.IMAGE,
                    hint ?: payload.contentType ?: detectMime(bytes), bytes)
            }
            item.safeOptString("revised_prompt", "").takeIf { it.isNotEmpty() }?.let(prompts::add)
        }
        return LLMResponse(prompts.joinToString("\n"), "end_turn", null, attachments)
    }

    /** Preserve the provider's signature rules without allocating a list for the whole image. */
    fun detectMime(bytes: ByteArray): String {
        if (bytes.size < 4) return "image/png"
        return when {
            bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte() && bytes[2] == 0x4E.toByte() && bytes[3] == 0x47.toByte() -> "image/png"
            bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() -> "image/jpeg"
            bytes[0] == 0x52.toByte() && bytes[1] == 0x49.toByte() && bytes[2] == 0x46.toByte() && bytes[3] == 0x46.toByte() -> "image/webp"
            bytes[0] == 0x47.toByte() && bytes[1] == 0x49.toByte() && bytes[2] == 0x46.toByte() -> "image/gif"
            else -> "image/png"
        }
    }
}
