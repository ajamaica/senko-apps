package com.usesenko.app.provider.gemini

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class GeminiHistoryEncoderTest {
    private fun user(text: String = "", vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.USER, text, contentParts = parts.toList())
    private fun assistant(vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.ASSISTANT, "", contentParts = parts.toList())
    private fun call(id: String = "id", signature: String? = null, args: JSONObject = JSONObject()) =
        AgentContentPart.ToolUse(id, "tool", args, signature)
    private fun result(id: String = "id", content: String = "") =
        AgentContentPart.ToolResult(id, "tool", content)
    private fun encode(
        messages: List<LLMMessage>, images: List<LLMMessage.ImagePart> = emptyList(),
        requiresSignature: Boolean = true, compress: (ByteArray) -> ByteArray = { it },
    ) = GeminiHistoryEncoder(compress, Base64.getEncoder()::encodeToString)
        .encode(messages, images, requiresSignature)
    private fun JSONArray.parts(index: Int) = getJSONObject(index).getJSONArray("parts")

    @Test fun emptyAndConsecutiveTurnsRemainSeparateWithCorrectRoles() {
        val output = encode(listOf(user(), user("again"), assistant(), assistant()))
        assertEquals(4, output.length())
        assertEquals(listOf("user", "user", "model", "model"),
            (0 until output.length()).map { output.getJSONObject(it).getString("role") })
        assertEquals(" ", output.parts(0).getJSONObject(0).getString("text"))
    }

    @Test fun emptyStructuredTextUsesPlaceholderButWhitespaceIsRetained() {
        val output = encode(listOf(user("ignored", AgentContentPart.Text("")),
            user("ignored", AgentContentPart.Text(""), AgentContentPart.Text(" "))))
        assertEquals("(empty)", output.parts(0).getJSONObject(0).getString("text"))
        assertEquals(" ", output.parts(1).getJSONObject(0).getString("text"))
        assertEquals(1, output.parts(1).length())
    }

    @Test fun unsignedCallDowngradesAllMatchingCallsAndResultsAcrossRoles() {
        val output = encode(listOf(user("", result()),
            assistant(call(signature = "signed")), user("", call(signature = "")),
            assistant(result(content = "answer"))))
        for (index in 0 until output.length()) assertTrue(output.parts(index).getJSONObject(0).has("text"))
        assertEquals("[Result of tool:  ]", output.parts(0).getJSONObject(0).getString("text"))
        assertEquals("[Called tool with: {}]", output.parts(1).getJSONObject(0).getString("text"))
    }

    @Test fun signatureIsSiblingAndWhitespaceCountsAsPresent() {
        val tool = call(signature = " ")
        val block = encode(listOf(assistant(tool))).parts(0).getJSONObject(0)
        assertEquals(" ", block.getString("thoughtSignature"))
        val function = block.getJSONObject("functionCall")
        assertFalse(function.has("thoughtSignature"))
        assertSame(tool.input, function.getJSONObject("args"))
    }

    @Test fun olderModelsIgnoreSignaturesAndNeverDowngrade() {
        val output = encode(listOf(assistant(call(), call(signature = "sig")), user("", result())),
            requiresSignature = false)
        for (index in 0..1) {
            val block = output.parts(0).getJSONObject(index)
            assertTrue(block.has("functionCall")); assertFalse(block.has("thoughtSignature"))
        }
        assertTrue(output.parts(1).getJSONObject(0).has("functionResponse"))
    }

    @Test fun ordinaryResultUsesSpaceForEmptyAndOmitsFalseError() {
        val blocks = encode(listOf(user("", result(), result(content = "bad").copy(isError = true)))).parts(0)
        val first = blocks.getJSONObject(0).getJSONObject("functionResponse").getJSONObject("response")
        val second = blocks.getJSONObject(1).getJSONObject("functionResponse").getJSONObject("response")
        assertEquals(" ", first.getString("result")); assertFalse(first.has("error"))
        assertTrue(second.getBoolean("error")); assertEquals("bad", second.getString("result"))
    }

    @Test fun callSummaryTruncatesOnlyAbove500Utf16CodeUnits() {
        for (length in listOf(500, 501)) {
            val args = JSONObject().put("x", "a".repeat(length - 8))
            assertEquals(length, args.toString().length)
            val summary = encode(listOf(assistant(call(args = args)))).parts(0).getJSONObject(0).getString("text")
            assertEquals("[Called tool with: " + args.toString().take(500) + (if (length > 500) "…" else "") + "]", summary)
        }
    }

    @Test fun resultSummaryPreservesErrorPrefixAndUtf16Truncation() {
        for (length in listOf(1000, 1001)) {
            val value = "r".repeat(length)
            val output = encode(listOf(assistant(call()), user("", result(content = value).copy(isError = true))))
            assertEquals("[Error from tool: " + value.take(1000) + (if (length > 1000) "…" else "") + "]",
                output.parts(1).getJSONObject(0).getString("text"))
        }
        val value = "a".repeat(999) + "🚀"
        val output = encode(listOf(assistant(call()), user("", result(content = value))))
        assertEquals("[Result of tool: ${value.take(1000)}…]", output.parts(1).getJSONObject(0).getString("text"))
    }

    @Test fun downgradedResultStillHasImageImmediatelyAfterSummary() {
        val output = encode(listOf(assistant(call()), user("", result().copy(
            imageData = byteArrayOf(1, 2), imageMimeType = "image/png"))))
        val parts = output.parts(1)
        assertTrue(parts.getJSONObject(0).has("text"))
        val image = parts.getJSONObject(1).getJSONObject("inlineData")
        assertEquals("image/png", image.getString("mimeType")); assertEquals("AQI=", image.getString("data"))
    }

    @Test fun onlyToolResultImagesAreCompressedAndMimeUsesIdentity() {
        val bytes = byteArrayOf(1, 2); val compressed = byteArrayOf(3)
        val seen = mutableListOf<ByteArray>()
        val output = encode(listOf(user("", AgentContentPart.ImageData(bytes, "image/webp"),
            result().copy(imageData = bytes, imageMimeType = "image/png")), user("last")),
            listOf(LLMMessage.ImagePart(bytes, "image/gif")), compress = { seen += it; compressed })
        assertEquals(1, seen.size); assertSame(bytes, seen.single())
        val image = output.parts(0).getJSONObject(2).getJSONObject("inlineData")
        assertEquals("image/jpeg", image.getString("mimeType")); assertEquals("Aw==", image.getString("data"))
        assertEquals("AQI=", output.parts(0).getJSONObject(0).getJSONObject("inlineData").getString("data"))
        assertEquals("image/gif", output.parts(1).getJSONObject(0).getJSONObject("inlineData").getString("mimeType"))
    }

    @Test fun toolImageMimeDefaultsToJpegAndEqualCopyStillCountsAsRecompression() {
        val bytes = byteArrayOf(1)
        val noMime = encode(listOf(user("", result().copy(imageData = bytes))))
        assertEquals("image/jpeg", noMime.parts(0).getJSONObject(1).getJSONObject("inlineData").getString("mimeType"))
        val copy = encode(listOf(user("", result().copy(imageData = bytes, imageMimeType = "image/png"))),
            compress = { it.copyOf() })
        assertEquals("image/jpeg", copy.parts(0).getJSONObject(1).getJSONObject("inlineData").getString("mimeType"))
    }

    @Test fun emptyToolImageIsSkippedButOtherEmptyImagesAreEncoded() {
        val output = encode(listOf(user("", result().copy(imageData = byteArrayOf()),
            AgentContentPart.ImageData(byteArrayOf(), "image/png")), user()),
            listOf(LLMMessage.ImagePart(byteArrayOf(), "image/webp")), compress = { error("Must not compress") })
        assertEquals(2, output.parts(0).length())
        assertEquals("", output.parts(0).getJSONObject(1).getJSONObject("inlineData").getString("data"))
        assertEquals("", output.parts(1).getJSONObject(0).getJSONObject("inlineData").getString("data"))
    }

    @Test fun structuredLastUserSuppressesLegacyImagesWithoutEarlierFallback() {
        val output = encode(listOf(user("earlier"), user("ignored", AgentContentPart.Text(""))),
            listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png")))
        assertEquals("earlier", output.parts(0).getJSONObject(0).getString("text"))
        assertEquals("(empty)", output.parts(1).getJSONObject(0).getString("text"))
        assertEquals(1, output.parts(0).length()); assertEquals(1, output.parts(1).length())
    }

    @Test fun legacyImagesPrecedeTextAndOnlyAppearOnLastUser() {
        val output = encode(listOf(user("first"), user("last"), assistant()),
            listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png")))
        assertEquals(1, output.parts(0).length())
        assertTrue(output.parts(1).getJSONObject(0).has("inlineData"))
        assertEquals("last", output.parts(1).getJSONObject(1).getString("text"))
        assertEquals(1, output.parts(2).length())
    }

    @Test fun reusedEncoderDoesNotRetainUnsignedIdsOrMutateInputs() {
        val encoder = GeminiHistoryEncoder({ it }, { "encoded" })
        val args = JSONObject().put("value", 1)
        val history = listOf(assistant(call(args = args)))
        val first = encoder.encode(history, emptyList(), true).toString()
        val second = encoder.encode(listOf(assistant(call(signature = "signed"))), emptyList(), true)
        assertTrue(second.parts(0).getJSONObject(0).has("functionCall"))
        assertEquals(first, encoder.encode(history, emptyList(), true).toString())
        assertEquals(1, args.length()); assertEquals(1, history.single().contentParts.size)
    }

    @Test fun imageFailurePropagatesAndPreventsLaterEncoding() {
        val expected = IllegalArgumentException("encoding unavailable")
        var calls = 0
        val encoder = GeminiHistoryEncoder({ it }, { calls++; throw expected })
        val caught = try {
            encoder.encode(listOf(user("", AgentContentPart.ImageData(byteArrayOf(1), "image/png"),
                AgentContentPart.ImageData(byteArrayOf(2), "image/png"))), emptyList(), false)
            null
        } catch (e: Exception) { e }
        assertSame(expected, caught); assertEquals(1, calls)
    }
}
