package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMMediaAttachment
import com.usesenko.app.data.model.LLMStreamChunk
import org.json.JSONObject
import java.io.BufferedReader

/** One turn of Codex image output. The caller owns the reader and platform decoding. */
internal class CodexImageStreamDecoder(
    private val decodeBase64: (String) -> ByteArray,
    private val detectMime: (ByteArray) -> String,
    private val emit: (LLMStreamChunk) -> Unit,
) {
    private var image: String? = null
    private var failed = false
    private var refusal: StringBuilder? = null

    fun consume(reader: BufferedReader) {
        while (true) {
            val line = reader.readLine() ?: break
            if (!line.startsWith("data:")) continue
            val payload = line.substring(5).removePrefix(" ")
            if (payload == "[DONE]") break
            val event = try { JSONObject(payload) } catch (_: Exception) { continue }
            accept(event)
        }
        finish()
    }

    private fun accept(event: JSONObject) {
        when (event.optString("type")) {
            "response.output_item.done" -> event.optJSONObject("item")?.let(::scanItem)
            "response.output_text.done", "response.output_text.delta" -> {
                val text = event.nonempty("text")
                if (text != null) refusal = StringBuilder(text)
                else event.nonempty("delta")?.let { delta ->
                    val buffer = refusal ?: StringBuilder().also { refusal = it }
                    buffer.append(delta)
                }
            }
            "response.completed" -> if (image == null) {
                event.optJSONObject("response")?.optJSONArray("output")?.let { output ->
                    for (index in 0 until output.length()) output.optJSONObject(index)?.let(::scanItem)
                }
            }
            "response.failed", "error" -> throw LLMError.ProviderError(
                event.optJSONObject("response")?.optJSONObject("error")?.nonempty("message")
                    ?: event.optJSONObject("error")?.nonempty("message")
                    ?: "Codex image generation failed")
        }
    }

    private fun scanItem(item: JSONObject) {
        when (item.optString("type")) {
            "image_generation_call" -> {
                failed = failed || item.optString("status") == "failed"
                item.nonempty("result")?.let { image = it }
            }
            "message", "output_text" -> {
                val content = item.optJSONArray("content")
                if (content == null) item.nonempty("text")?.let { refusal = StringBuilder(it) }
                else for (index in 0 until content.length()) {
                    val part = content.optJSONObject(index) ?: continue
                    if (part.optString("type").contains("text")) {
                        part.nonempty("text")?.let { refusal = StringBuilder(it) }
                    }
                }
            }
        }
    }

    private fun finish() {
        image?.let { encoded ->
            val bytes = try { decodeBase64(encoded) } catch (error: Exception) {
                throw LLMError.ProviderError("Failed to decode generated image: ${error.message}")
            }
            if (bytes.isNotEmpty()) {
                emit(LLMStreamChunk.MediaAttachment(LLMMediaAttachment(
                    LLMMediaAttachment.MediaType.IMAGE, detectMime(bytes), bytes)))
                emit(LLMStreamChunk.Finished("end_turn"))
                return
            }
        }
        if (failed || refusal != null) {
            val reason = refusal?.toString()?.trim()?.takeIf { it.isNotBlank() }
            throw LLMError.ProviderError("Image generation was rejected by the safety system" +
                if (reason == null) "." else ": $reason")
        }
        throw LLMError.ProviderError("No image data in Codex response")
    }

    private fun JSONObject.nonempty(key: String): String? = optString(key).takeIf { it.isNotEmpty() }
}
