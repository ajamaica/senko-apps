package com.usesenko.app.provider.gemini

import com.usesenko.app.data.model.LLMMediaAttachment.MediaType
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class GeminiResultDecoderTest {
    private fun decoder() = GeminiResultDecoder(Base64.getDecoder()::decode) {}
    private fun response(parts: JSONArray = JSONArray(), reason: Any? = null) = JSONObject()
        .put("candidates", JSONArray().put(JSONObject()
            .put("content", JSONObject().put("parts", parts)).put("finishReason", reason)))
    private fun inline(mime: Any? = "image/png", data: Any? = "AQI=") = JSONObject()
        .put("inlineData", JSONObject().put("mimeType", mime).put("data", data))

    @Test fun absentCandidateStillDecodesUsageMetadata() {
        val result = decoder().decode(JSONObject().put("usageMetadata",
            JSONObject().put("promptTokenCount", 4).put("candidatesTokenCount", 2)))
        assertEquals("", result.text)
        assertEquals("", result.thinking)
        assertTrue(result.calls.isEmpty())
        assertNull(result.finishReason)
        assertEquals(4, result.usage?.inputTokens)
        assertEquals(2, result.usage?.outputTokens)
    }

    @Test fun onlyFirstCandidateContributes() {
        val json = response(JSONArray().put(JSONObject().put("text", "first")))
        json.getJSONArray("candidates").put(response(JSONArray().put(JSONObject().put("text", "second")))
            .getJSONArray("candidates").getJSONObject(0))
        assertEquals("first", decoder().decode(json).text)
    }

    @Test fun thoughtAndTextJoinInTheirOwnOrderAndNullTextIsEmpty() {
        val parts = JSONArray()
            .put(JSONObject().put("text", "one"))
            .put(JSONObject().put("text", "think").put("thought", true))
            .put(JSONObject().put("text", JSONObject.NULL))
            .put(JSONObject().put("text", "two"))
            .put(JSONObject().put("text", "!").put("thought", "true"))
        val result = decoder().decode(response(parts))
        assertEquals("onetwo", result.text)
        assertEquals("think!", result.thinking)
    }

    @Test fun missingContentAndWrongContainerTypesRemainEmpty() {
        for (json in listOf(JSONObject(), JSONObject("""{"candidates":[null]}"""),
            JSONObject("""{"candidates":[{"content":4}]}"""),
            JSONObject("""{"candidates":[{"content":{"parts":{}}}]}"""))) {
            val result = decoder().decode(json)
            assertEquals("", result.text)
            assertTrue(result.calls.isEmpty())
            assertTrue(result.media.isEmpty())
        }
    }

    @Test fun malformedPartFailsBeforeAnyMediaCallback() {
        var calls = 0
        val decoder = GeminiResultDecoder({ calls++; byteArrayOf() }) { calls++ }
        val failure = runCatching { decoder.decode(response(JSONArray().put(inline()).put(3)), true) }.exceptionOrNull()
        assertTrue(failure is JSONException)
        assertEquals(0, calls)
    }

    @Test fun callsKeepArgsIdentityAndSiblingSignature() {
        val args = JSONObject().put("x", 1)
        val part = JSONObject().put("thoughtSignature", "signed")
            .put("functionCall", JSONObject().put("name", "run").put("args", args).put("thoughtSignature", "wrong"))
        val call = decoder().decode(response(JSONArray().put(part))).calls.single()
        assertEquals("run", call.first)
        assertSame(args, call.second)
        assertEquals("signed", call.third)
    }

    @Test fun emptyCallNamesAreDroppedAndMissingArgsDefaultToObject() {
        val parts = JSONArray().put(JSONObject().put("functionCall", JSONObject()))
            .put(JSONObject().put("functionCall", JSONObject().put("name", JSONObject.NULL)))
            .put(JSONObject().put("thoughtSignature", " ")
                .put("functionCall", JSONObject().put("name", " ").put("args", JSONArray())))
        val call = decoder().decode(response(parts)).calls.single()
        assertEquals(" ", call.first)
        assertEquals(0, call.second.length())
        assertEquals(" ", call.third)
    }

    @Test fun missingNullAndEmptySignaturesBecomeNull() {
        for (signature in listOf(null, JSONObject.NULL, "")) {
            val part = JSONObject().put("thoughtSignature", signature)
                .put("functionCall", JSONObject().put("name", "run"))
            assertNull(decoder().decode(response(JSONArray().put(part))).calls.single().third)
        }
    }

    @Test fun finishReasonsPreserveNormalizationAndAbsence() {
        for ((raw, expected) in listOf("STOP" to "end_turn", "MAX_TOKENS" to "max_tokens",
            "SAFETY" to "safety", " " to " ", "" to null, null to null, JSONObject.NULL to null)) {
            assertEquals(expected, decoder().decode(response(reason = raw)).finishReason)
        }
    }

    @Test fun usagePreservesCoercionZeroDefaultsAndNegativeCounts() {
        val json = response().put("usageMetadata",
            JSONObject().put("promptTokenCount", "-2").put("candidatesTokenCount", JSONObject.NULL))
        val usage = decoder().decode(json).usage!!
        assertEquals(-2, usage.inputTokens)
        assertEquals(0, usage.outputTokens)
        assertNull(decoder().decode(response()).usage)
    }

    @Test fun streamModeNeverDecodesOrLogsMedia() {
        val decoder = GeminiResultDecoder({ error("must not decode") }) { error("must not log") }
        assertTrue(decoder.decode(response(JSONArray().put(inline()))).media.isEmpty())
    }

    @Test fun mediaKeepsOrderMimeAndTypeIncludingFallback() {
        val mimes = listOf("image/png", "audio/wav", "video/mp4", "application/custom", "IMAGE/PNG")
        val parts = JSONArray().apply { mimes.forEach { put(inline(it)) } }
        val media = decoder().decode(response(parts), true).media
        assertEquals(mimes, media.map { it.mimeType })
        assertEquals(listOf(MediaType.IMAGE, MediaType.AUDIO, MediaType.VIDEO, MediaType.IMAGE, MediaType.IMAGE),
            media.map { it.type })
        media.forEach { assertArrayEquals(byteArrayOf(1, 2), it.data) }
    }

    @Test fun emptyOrNullMediaFieldsAreIgnoredBeforeDecoding() {
        val decoder = GeminiResultDecoder({ error("must not decode") }) { error("must not log") }
        val parts = JSONArray().put(inline("", "x")).put(inline(JSONObject.NULL, "x"))
            .put(inline("image/png", "")).put(inline("image/png", JSONObject.NULL))
        assertTrue(decoder.decode(response(parts), true).media.isEmpty())
    }

    @Test fun badBase64LogsFailureAndLaterMediaStillDecodes() {
        val logs = mutableListOf<String>()
        val decoder = GeminiResultDecoder(Base64.getDecoder()::decode, logs::add)
        val media = decoder.decode(response(JSONArray().put(inline(data = "!!")).put(inline())), true).media
        assertEquals(1, media.size)
        assertEquals(2, logs.size)
        assertTrue(logs.first().startsWith("gemini inlineData base64 decode failed:"))
        assertEquals("gemini inlineData received: mime=image/png bytes=2", logs.last())
    }

    @Test fun textCallAndMediaCanShareOnePartWithoutInputMutation() {
        val part = inline().put("text", "reply").put("functionCall", JSONObject().put("name", "run"))
        val json = response(JSONArray().put(part))
        val before = json.toString()
        repeat(2) {
            val result = decoder().decode(json, true)
            assertEquals("reply", result.text)
            assertEquals("run", result.calls.single().first)
            assertEquals(1, result.media.size)
        }
        assertEquals(before, json.toString())
    }
}
