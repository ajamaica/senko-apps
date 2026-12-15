package com.usesenko.app.sandbox.offload

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class NfcCodecTest {
    @Test fun decodesUtf8TextRecord() {
        val payload = byteArrayOf(0x02) + "en".toByteArray() + "Hola ñ".toByteArray()
        assertEquals(NfcCodec.TextRecord("en", "Hola ñ"), NfcCodec.decodeText(payload))
    }

    @Test fun decodesUtf16TextRecord() {
        val payload = byteArrayOf(0x82.toByte()) + "ja".toByteArray() + "こんにちは".toByteArray(Charsets.UTF_16)
        assertEquals(NfcCodec.TextRecord("ja", "こんにちは"), NfcCodec.decodeText(payload))
    }

    @Test fun rejectsMalformedTextRecord() {
        assertNull(NfcCodec.decodeText(ByteArray(0)))
        assertNull(NfcCodec.decodeText(byteArrayOf(0x05, 'e'.code.toByte())))
    }

    @Test fun promptUriRoundTrips() {
        val prompt = "Start my work day: check calendar & email + 50% focus"
        val uri = NfcCodec.promptUri(prompt)
        assertEquals(
            "senko://action/prompt?text=Start%20my%20work%20day%3A%20check%20calendar%20%26%20email%20%2B%2050%25%20focus",
            uri,
        )
        assertEquals(prompt, NfcCodec.promptFromUri(uri))
        assertEquals("¿Qué tal? 🌮", NfcCodec.promptFromUri(NfcCodec.promptUri("¿Qué tal? 🌮")))
    }

    @Test fun ignoresOtherUris() {
        assertNull(NfcCodec.promptFromUri("https://example.com/?text=hi"))
        assertNull(NfcCodec.promptFromUri("senko://action/new_chat"))
        assertNull(NfcCodec.promptFromUri("senko://action/prompt?text=%20%20"))
        assertNull(NfcCodec.promptFromUri("senko://action/prompt"))
        assertEquals("hi", NfcCodec.promptFromUri("senko://action/prompt?x=1&text=hi"))
    }

    @Test fun utf8AndHex() {
        assertEquals("abc", NfcCodec.utf8OrNull("abc".toByteArray()))
        assertNull(NfcCodec.utf8OrNull(byteArrayOf(0xFF.toByte(), 0xFE.toByte())))
        assertEquals("00A0FF", NfcCodec.hex(byteArrayOf(0, 0xA0.toByte(), 0xFF.toByte())))
    }
}
