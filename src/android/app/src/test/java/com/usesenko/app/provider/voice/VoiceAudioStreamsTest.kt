package com.usesenko.app.provider.voice

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class VoiceAudioStreamsTest {
    private fun line(vararg audio: JSONObject) = "data: " + JSONObject().put("choices",
        JSONArray().apply { audio.forEach { put(JSONObject().put("delta", JSONObject().put("audio", it))) } })
    private fun audio(data: String? = null, transcript: String? = null) =
        JSONObject().put("data", data).put("transcript", transcript)
    private fun openRouter() = OpenRouterAudioStream(Base64.getDecoder()::decode)
    private fun xunfei() = XunfeiAudioStream(Base64.getDecoder()::decode)
    private fun frame(data: String? = null, status: Int = 0) = JSONObject().put("code", 0)
        .put("data", JSONObject().put("audio", data).put("status", status)).toString()
    private fun errorMessage(action: () -> Any?): String? {
        val error = runCatching(action).exceptionOrNull()
        assertTrue(error is VoiceProviderException.Parse)
        return error!!.message
    }

    @Test fun openRouterFramingIgnoresNonDataAndRecognizesTrimmedSentinel() {
        val stream = openRouter()
        for (line in listOf("", ": ping", "event: message", " data: [DONE]", "data: broken")) {
            assertTrue(stream.acceptLine(line))
        }
        assertTrue(stream.acceptLine(line(audio("AQ==")).replace("data: ", "data:")))
        assertFalse(stream.acceptLine("data:  [DONE] \t"))
        assertArrayEquals(byteArrayOf(1), stream.finish("model"))
    }

    @Test fun openRouterConcatenatesEveryChoiceInWireOrder() {
        val stream = openRouter()
        stream.acceptLine(line(audio("AQ==", "one"), audio("AgM=", "two")))
        stream.acceptLine(line(audio("BA==", "!")))
        assertArrayEquals(byteArrayOf(1, 2, 3, 4), stream.finish("model"))
        assertEquals(7, stream.transcriptLength)
    }

    @Test fun openRouterSkipsMissingAudioAndWrongShapeWithoutCapturingText() {
        val stream = openRouter()
        stream.acceptLine("""data: {"choices":[null,{"delta":{"content":"not an audio transcript"}},{"delta":{"audio":[]}}]}""")
        assertEquals(0, stream.transcriptLength)
        assertEquals("Parse failed: OpenRouter returned no audio data for model", errorMessage { stream.finish("model") })
    }

    @Test fun openRouterBadAudioStillKeepsTranscriptAndLaterGoodAudio() {
        val stream = openRouter()
        stream.acceptLine(line(audio("!!", "first")))
        stream.acceptLine(line(audio("AQ==", "second")))
        assertEquals(11, stream.transcriptLength)
        assertArrayEquals(byteArrayOf(1), stream.finish("model"))
    }

    @Test fun openRouterEmptyDecodedFrameIsNotAudio() {
        val stream = OpenRouterAudioStream { byteArrayOf() }
        stream.acceptLine(line(audio("anything", "heard")))
        assertEquals("Parse failed: OpenRouter returned no audio data for model (transcript: heard)",
            errorMessage { stream.finish("model") })
    }

    @Test fun openRouterLongTranscriptKeepsExactCountAndFirst80Utf16Units() {
        val stream = openRouter()
        val text = "x".repeat(79) + "🚀" + "end"
        stream.acceptLine(line(audio(transcript = text.take(80))))
        stream.acceptLine(line(audio(transcript = text.drop(80))))
        repeat(1000) { stream.acceptLine(line(audio(transcript = "y".repeat(1000)))) }
        assertEquals(text.length + 1_000_000, stream.transcriptLength)
        assertEquals("Parse failed: OpenRouter returned no audio data for model (transcript: ${text.take(80)})",
            errorMessage { stream.finish("model") })
    }

    @Test fun openRouterOutputCopiesDoNotMutateAccumulatedAudio() {
        val stream = openRouter()
        stream.acceptLine(line(audio("AQI=")))
        stream.finish("model")[0] = 9
        assertArrayEquals(byteArrayOf(1, 2), stream.finish("model"))
    }

    @Test fun xunfeiAccumulatesFramesAndIncludesFinalFrameBeforeCompletion() {
        val stream = xunfei()
        assertEquals(XunfeiAudioStream.Update.More, stream.accept(frame("AQ==", 1)))
        assertEquals(XunfeiAudioStream.Update.Complete, stream.accept(frame("AgM=", 2)))
        assertArrayEquals(byteArrayOf(1, 2, 3), stream.finish().getOrThrow())
    }

    @Test fun xunfeiVendorErrorPrecedesAudioAndFinalStatus() {
        var decoded = false
        val stream = XunfeiAudioStream { decoded = true; byteArrayOf(1) }
        assertEquals(XunfeiAudioStream.Update.Rejected("Xunfei TTS error code 12: bad request"),
            stream.accept("""{"code":12,"message":"bad request","data":{"audio":"AQ==","status":2}}"""))
        assertFalse(decoded)
    }

    @Test fun xunfeiMalformedAndMissingDataFramesAreIgnored() {
        val stream = xunfei()
        for (text in listOf("bad", "[]", "{}", """{"data":null}""", """{"data":3}""")) {
            assertEquals(XunfeiAudioStream.Update.More, stream.accept(text))
        }
        assertEquals("Parse failed: Xunfei TTS empty audio", stream.finish().exceptionOrNull()?.message)
    }

    @Test fun xunfeiMissingCodeMeansSuccessAndNumericStringStatusCompletes() {
        val stream = xunfei()
        assertEquals(XunfeiAudioStream.Update.Complete,
            stream.accept("""{"data":{"audio":"AQ==","status":"2"}}"""))
        assertArrayEquals(byteArrayOf(1), stream.finish().getOrThrow())
    }

    @Test fun xunfeiInvalidFinalAudioCompletesUsingEarlierBytes() {
        val stream = xunfei()
        stream.accept(frame("AQ=="))
        assertEquals(XunfeiAudioStream.Update.Complete, stream.accept(frame("!!", 2)))
        assertArrayEquals(byteArrayOf(1), stream.finish().getOrThrow())
    }

    @Test fun xunfeiEmptyFinalAudioProducesParseFailure() {
        val stream = xunfei()
        assertEquals(XunfeiAudioStream.Update.Complete, stream.accept(frame(status = 2)))
        assertEquals("Parse failed: Xunfei TTS empty audio", stream.finish().exceptionOrNull()?.message)
    }

    @Test fun codecFailureIsIgnoredButDoesNotHideTerminalStatus() {
        val stream = XunfeiAudioStream { throw AssertionError("codec unavailable") }
        assertEquals(XunfeiAudioStream.Update.Complete, stream.accept(frame("encoded", 2)))
        assertTrue(stream.finish().isFailure)
    }

    @Test fun decoderInstancesDoNotShareAudioOrTranscript() {
        val first = openRouter()
        first.acceptLine(line(audio("AQ==", "one")))
        val second = openRouter()
        assertEquals(0, second.transcriptLength)
        errorMessage { second.finish("second") }
        val one = xunfei()
        one.accept(frame("AQ=="))
        assertTrue(xunfei().finish().isFailure)
    }
}
