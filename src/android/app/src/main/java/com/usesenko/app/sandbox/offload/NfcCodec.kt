package com.usesenko.app.sandbox.offload

import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction
import java.nio.charset.StandardCharsets

/** Framework-free NDEF helpers for `android-nfc` (JVM-testable). */
internal object NfcCodec {
    /** Deep link a tag carries to open a new Senko chat with [text] in the composer (not sent). */
    const val PROMPT_URI_PREFIX = "senko://action/prompt?text="

    /** Longest prompt a tag link may carry; the deep link drops anything longer. */
    const val MAX_PROMPT_CHARS = 2000

    data class TextRecord(val language: String, val text: String)

    /** Decodes an NFC Forum Text record payload (status byte, language code, text). Null when malformed. */
    fun decodeText(payload: ByteArray): TextRecord? {
        if (payload.isEmpty()) return null
        val status = payload[0].toInt() and 0xFF
        val utf16 = status and 0x80 != 0
        val langLength = status and 0x3F
        if (1 + langLength > payload.size) return null
        val language = String(payload, 1, langLength, StandardCharsets.US_ASCII)
        val charset = if (utf16) StandardCharsets.UTF_16 else StandardCharsets.UTF_8
        val text = String(payload, 1 + langLength, payload.size - 1 - langLength, charset)
        return TextRecord(language, text)
    }

    /** `senko://action/prompt?text=…` for [prompt]: percent-encoded, spaces as `%20`. */
    fun promptUri(prompt: String): String =
        PROMPT_URI_PREFIX + URLEncoder.encode(prompt, "UTF-8").replace("+", "%20")

    /** The prompt carried by a Senko tag link, or null when [uri] is not one. */
    fun promptFromUri(uri: String): String? {
        val parsed = runCatching { URI(uri) }.getOrNull() ?: return null
        if (parsed.scheme != "senko" || parsed.host != "action" || parsed.path != "/prompt") return null
        val raw = parsed.rawQuery ?: return null
        val value = raw.split('&').firstOrNull { it.startsWith("text=") }?.removePrefix("text=") ?: return null
        return runCatching { URLDecoder.decode(value, "UTF-8") }.getOrNull()?.takeIf { it.isNotBlank() }
    }

    /** The payload as text when it is valid UTF-8, else null. */
    fun utf8OrNull(bytes: ByteArray): String? = try {
        StandardCharsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes))
            .toString()
    } catch (_: CharacterCodingException) {
        null
    }

    fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02X".format(it.toInt() and 0xFF) }
}
