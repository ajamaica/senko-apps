package com.usesenko.app.provider.voice

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Base64

class VoiceResponseDecoderTest {
    private fun raw(text: String) = text.toByteArray(Charsets.UTF_8)
    private fun decoder() = VoiceResponseDecoder(Base64.getDecoder()::decode, VoiceProvider::wrapPcm16InWav)
    private fun failure(message: String, action: () -> Any?) {
        val error = runCatching(action).exceptionOrNull()
        assertTrue("Expected Parse, got $error", error is VoiceProviderException.Parse)
        assertEquals("Parse failed: $message", error!!.message)
    }

    @Test fun miniMaxPrefersHexOverBase64AndLegacyAudio() {
        val decoder = VoiceResponseDecoder({ error("hex must win") }, { _, _ -> error("no wrapping") })
        assertArrayEquals(byteArrayOf(0, 127, -1),
            decoder.miniMax(raw("""{"data":{"audio":"007fFF"},"audio":{"audio":"ignored"}}""")))
    }

    @Test fun miniMaxHexRetainsUnicodeDigitSupport() {
        assertArrayEquals(byteArrayOf(0x1f), decoder().miniMax(raw("""{"data":{"audio":"１Ｆ"}}""")))
    }

    @Test fun miniMaxSupportsBothBase64Envelopes() {
        for (envelope in listOf("data", "audio")) {
            assertArrayEquals(byteArrayOf(1, 2), decoder().miniMax(raw("""{"$envelope":{"audio":"AQI="}}""")))
        }
    }

    @Test fun miniMaxErrorPrecedesAudioAndBlankMessageGetsFallback() {
        failure("MiniMax TTS error [2054]: unknown error") {
            decoder().miniMax(raw("""{"base_resp":{"status_code":2054,"status_msg":" "},"data":{"audio":"00"}}"""))
        }
    }

    @Test fun invalidPreferredMiniMaxAudioDoesNotFallBackToLegacy() {
        failure("MiniMax TTS: data.audio is neither hex nor base64") {
            decoder().miniMax(raw("""{"data":{"audio":"!!"},"audio":{"audio":"AQI="}}"""))
        }
    }

    @Test fun emptyPreferredMiniMaxAudioFallsBackAndInvalidEnvelopeFails() {
        assertArrayEquals(byteArrayOf(1, 2), decoder().miniMax(raw("""{"data":{"audio":""},"audio":{"audio":"AQI="}}""")))
        for (json in listOf("broken", "{}", """{"audio":{"audio":"!!"}}""")) {
            failure("Unexpected MiniMax TTS response format") { decoder().miniMax(raw(json)) }
        }
    }

    @Test fun doubaoConcatenatesSuccessfulFramesAndSkipsMalformedOrFailedOnes() {
        val response = listOf("broken", """{"code":1,"data":"AQ=="}""", """{"data":"AQ=="}""",
            """{"code":0,"data":"!!"}""", """{"code":0,"data":"AQ=="}""",
            """{"code":"0","data":"AgM="}""").joinToString("\n")
        assertArrayEquals(byteArrayOf(1, 2, 3), decoder().doubaoAudio(raw(response)))
    }

    @Test fun doubaoEmptyDecodeDoesNotCountAsAudioAndPreviewIsByteLimited() {
        val bytes = raw("界".repeat(200))
        val preview = bytes.copyOfRange(0, 500).toString(Charsets.UTF_8)
        failure("Doubao v3 TTS: no audio frames in response. Raw: $preview") { decoder().doubaoAudio(bytes) }
        val empty = VoiceResponseDecoder({ byteArrayOf() }, { b, _ -> b })
        val json = """{"code":0,"data":"encoded"}"""
        failure("Doubao v3 TTS: no audio frames in response. Raw: $json") { empty.doubaoAudio(raw(json)) }
    }

    @Test fun doubaoTextKeepsLanguageAndConvertsMilliseconds() {
        val result = decoder().doubaoText(raw("""{"result":{"text":" hello "},"audio_info":{"duration":"1250"}}"""), "zh-CN")
        assertEquals(VoiceInputResponse(" hello ", "zh-CN", 1.25), result)
    }

    @Test fun doubaoMissingTextAndJvmJsonNullAreEmpty() {
        assertEquals("", decoder().doubaoText(raw("""{"result":{}}"""), null).text)
        assertEquals("", decoder().doubaoText(raw("""{"result":{"text":null}}"""), null).text)
        assertNull(decoder().doubaoText(raw("""{"result":{},"audio_info":{"duration":"bad"}}"""), null).durationSeconds)
        failure("Unexpected Doubao v3 ASR response format") { decoder().doubaoText(raw("{}"), null) }
    }

    private fun xunfeiEnvelope(text: String): ByteArray {
        val encoded = Base64.getEncoder().encodeToString(raw(text))
        return raw("""{"header":{"code":0},"payload":{"result":{"text":"$encoded"}}}""")
    }

    @Test fun xunfeiCollectsEveryWordAlternativeInOrder() {
        val data = xunfeiEnvelope("""{"ws":[null,{"cw":[{"w":"你"},{"w":"好"},3,{}]},{"cw":[{"w":"!"}]}]}""")
        assertEquals(VoiceInputResponse("你好!", "zh"), decoder().xunfeiText(data, "zh"))
    }

    @Test fun xunfeiRequiresSuccessfulHeaderAndValidEncodedJson() {
        for (text in listOf("{}", """{"header":{"code":1}}""",
            """{"header":{"code":0},"payload":{"result":{"text":"!!"}}}""")) {
            failure("Unexpected Xunfei ASR response format") { decoder().xunfeiText(raw(text), null) }
        }
        failure("Unexpected Xunfei ASR response format") {
            decoder().xunfeiText(xunfeiEnvelope("not json"), null)
        }
    }

    @Test fun xunfeiMissingWordsIsSuccessfulEmptyTranscript() {
        assertEquals(VoiceInputResponse("", "en"), decoder().xunfeiText(xunfeiEnvelope("{}"), "en"))
    }

    private fun gemini(vararg inline: JSONObject): ByteArray = raw(JSONObject()
        .put("candidates", JSONArray().put(JSONObject().put("content",
            JSONObject().put("parts", JSONArray().apply { inline.forEach { put(JSONObject().put("inlineData", it)) } }))))
        .toString())

    @Test fun geminiSkipsBadAudioAndUsesFirstDecodablePart() {
        val result = decoder().geminiAudio(gemini(
            JSONObject().put("data", "!!"),
            JSONObject().put("data", "AQI=").put("mimeType", "audio/WAV"),
            JSONObject().put("data", "AwQ=").put("mimeType", "audio/wav"),
        ))
        assertArrayEquals(byteArrayOf(1, 2), result)
    }

    @Test fun geminiWrapsPcmAtDeclaredRateWithUnchangedPayload() {
        val result = decoder().geminiAudio(gemini(
            JSONObject().put("data", "AQI=").put("mimeType", "audio/L16;rate=16000;channels=1")))
        assertEquals("RIFF", result.copyOfRange(0, 4).toString(Charsets.US_ASCII))
        assertEquals(16000, ByteBuffer.wrap(result, 24, 4).order(ByteOrder.LITTLE_ENDIAN).int)
        assertArrayEquals(byteArrayOf(1, 2), result.copyOfRange(44, result.size))
    }

    @Test fun geminiRateFallbackAndZeroRemainDistinct() {
        val rates = mutableListOf<Int>()
        val decoder = VoiceResponseDecoder({ byteArrayOf(1) }, { bytes, rate -> rates += rate; bytes })
        for (mime in listOf("", "audio/L16", "rate=bad", "RATE=16000", "rate=2147483648", "rate=0")) {
            decoder.geminiAudio(gemini(JSONObject().put("data", "x").put("mimeType", mime)))
        }
        assertEquals(listOf(24000, 24000, 24000, 24000, 24000, 0), rates)
    }

    @Test fun geminiDistinguishesMissingEnvelopeFromNoAudio() {
        failure("Unexpected Gemini TTS response") { decoder().geminiAudio(raw("{}")) }
        failure("No audio in Gemini TTS response") { decoder().geminiAudio(gemini()) }
    }

    @Test fun deepgramUsesFirstChannelAndAlternativeAndPreservesWhitespace() {
        val json = """{"results":{"channels":[{"alternatives":[{"transcript":" first "},{"transcript":"other"}]},{"alternatives":[{"transcript":"second"}]}]}}"""
        assertEquals(VoiceInputResponse(" first ", "en"), decoder().deepgramText(raw(json), "en"))
        failure("Unexpected Deepgram ASR response") { decoder().deepgramText(raw("{}"), null) }
    }

    @Test fun mimoTextKeepsContentAndSecondsWithoutAddingLanguage() {
        val json = """{"choices":[{"message":{"content":" hello "}}],"usage":{"seconds":"1.5"}}"""
        assertEquals(VoiceInputResponse(" hello ", durationSeconds = 1.5), decoder().mimoText(raw(json)))
        assertEquals("", decoder().mimoText(raw("""{"choices":[{"message":{}}]}""")).text)
        failure("Unexpected MiMo ASR response format") { decoder().mimoText(raw("{}")) }
    }

    @Test fun mimoAudioDecodesFirstMessageOnly() {
        val json = """{"choices":[{"message":{"audio":{"data":"AQI="}}},{"message":{"audio":{"data":"Aw=="}}}]}"""
        assertArrayEquals(byteArrayOf(1, 2), decoder().mimoAudio(raw(json)))
        for (bad in listOf("{}", """{"choices":[{"message":{"audio":{"data":"!!"}}}]}""")) {
            failure("Unexpected MiMo TTS response format") { decoder().mimoAudio(raw(bad)) }
        }
    }
}
