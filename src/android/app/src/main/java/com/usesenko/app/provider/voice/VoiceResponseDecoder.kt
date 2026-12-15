package com.usesenko.app.provider.voice

import org.json.JSONObject
import java.io.ByteArrayOutputStream

/** Vendor envelopes, independent of HTTP, Android codecs and request construction. */
internal class VoiceResponseDecoder(
    private val base64: (String) -> ByteArray,
    private val wav: (ByteArray, Int) -> ByteArray,
) {
    private fun json(raw: ByteArray): JSONObject? =
        runCatching { JSONObject(raw.toString(Charsets.UTF_8)) }.getOrNull()

    private fun decode(value: String?): ByteArray? = value?.takeIf(String::isNotEmpty)?.let {
        runCatching { base64(it) }.getOrNull()
    }

    private fun fail(message: String): Nothing = throw VoiceProviderException.Parse(message)

    private fun firstMessage(json: JSONObject?): JSONObject? =
        json?.optJSONArray("choices")?.optJSONObject(0)?.optJSONObject("message")

    fun miniMax(raw: ByteArray): ByteArray {
        val root = json(raw)
        root?.optJSONObject("base_resp")?.let {
            val code = it.optInt("status_code", 0)
            if (code != 0) fail("MiniMax TTS error [$code]: ${it.optString("status_msg").ifBlank { "unknown error" }}")
        }
        root?.optJSONObject("data")?.optString("audio")?.takeIf(String::isNotEmpty)?.let {
            return hex(it) ?: decode(it) ?: fail("MiniMax TTS: data.audio is neither hex nor base64")
        }
        return decode(root?.optJSONObject("audio")?.optString("audio"))
            ?: fail("Unexpected MiniMax TTS response format")
    }

    private fun hex(value: String): ByteArray? {
        if (value.isEmpty() || value.length % 2 != 0) return null
        val bytes = ByteArray(value.length / 2)
        for (index in bytes.indices) {
            val high = Character.digit(value[index * 2], 16)
            val low = Character.digit(value[index * 2 + 1], 16)
            if (high < 0 || low < 0) return null
            bytes[index] = ((high shl 4) or low).toByte()
        }
        return bytes
    }

    fun doubaoAudio(raw: ByteArray): ByteArray {
        val output = ByteArrayOutputStream()
        // Iterate lines without allocating a list containing the entire response.
        raw.toString(Charsets.UTF_8).splitToSequence('\n').forEach { line ->
            val frame = runCatching { JSONObject(line) }.getOrNull()
            if (frame?.optInt("code", -1) == 0) {
                decode(frame.optString("data"))?.let(output::write)
            }
        }
        if (output.size() == 0) {
            val preview = raw.copyOfRange(0, minOf(raw.size, 500)).toString(Charsets.UTF_8)
            fail("Doubao v3 TTS: no audio frames in response. Raw: $preview")
        }
        return output.toByteArray()
    }

    fun doubaoText(raw: ByteArray, language: String?): VoiceInputResponse {
        val root = json(raw)
        val text = root?.optJSONObject("result")?.optString("text")
            ?: fail("Unexpected Doubao v3 ASR response format")
        val milliseconds = root.optJSONObject("audio_info")?.optDouble("duration")?.takeUnless(Double::isNaN)
        return VoiceInputResponse(text, language, milliseconds?.div(1000))
    }

    fun xunfeiText(raw: ByteArray, language: String?): VoiceInputResponse {
        val message = "Unexpected Xunfei ASR response format"
        val root = json(raw) ?: fail(message)
        if (root.optJSONObject("header")?.optInt("code", -1) != 0) fail(message)
        val decoded = decode(root.optJSONObject("payload")?.optJSONObject("result")?.optString("text"))
            ?.let(::json) ?: fail(message)
        val words = decoded.optJSONArray("ws")
        val text = buildString {
            for (index in 0 until (words?.length() ?: 0)) {
                val alternatives = words!!.optJSONObject(index)?.optJSONArray("cw") ?: continue
                for (word in 0 until alternatives.length()) {
                    alternatives.optJSONObject(word)?.optString("w")?.let(::append)
                }
            }
        }
        return VoiceInputResponse(text, language)
    }

    fun geminiAudio(raw: ByteArray): ByteArray {
        val parts = json(raw)?.optJSONArray("candidates")?.optJSONObject(0)
            ?.optJSONObject("content")?.optJSONArray("parts")
            ?: fail("Unexpected Gemini TTS response")
        for (index in 0 until parts.length()) {
            val inline = parts.optJSONObject(index)?.optJSONObject("inlineData") ?: continue
            val bytes = decode(inline.optString("data")) ?: continue
            val mime = inline.optString("mimeType").ifBlank { "audio/L16;rate=24000" }
            if ("wav" in mime.lowercase()) return bytes
            val rate = mime.substringAfter("rate=", "").takeWhile(Char::isDigit).toIntOrNull() ?: 24000
            return wav(bytes, rate)
        }
        fail("No audio in Gemini TTS response")
    }

    fun deepgramText(raw: ByteArray, language: String?): VoiceInputResponse {
        val text = json(raw)?.optJSONObject("results")?.optJSONArray("channels")?.optJSONObject(0)
            ?.optJSONArray("alternatives")?.optJSONObject(0)?.optString("transcript")
            ?: fail("Unexpected Deepgram ASR response")
        return VoiceInputResponse(text, language)
    }

    fun mimoText(raw: ByteArray): VoiceInputResponse {
        val root = json(raw)
        val text = firstMessage(root)?.optString("content")
            ?: fail("Unexpected MiMo ASR response format")
        val seconds = root?.optJSONObject("usage")?.optDouble("seconds")?.takeUnless(Double::isNaN)
        return VoiceInputResponse(text, durationSeconds = seconds)
    }

    fun mimoAudio(raw: ByteArray): ByteArray =
        decode(firstMessage(json(raw))?.optJSONObject("audio")?.optString("data"))
            ?: fail("Unexpected MiMo TTS response format")
}
