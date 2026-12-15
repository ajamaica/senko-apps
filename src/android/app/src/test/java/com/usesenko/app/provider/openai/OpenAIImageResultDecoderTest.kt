package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMResponse
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenAIImageResultDecoderTest {
    private val jpeg = byteArrayOf(0xff.toByte(), 0xd8.toByte(), 0, 0)
    private fun decode(json: String, base64: (String) -> ByteArray = { jpeg },
                       download: (String) -> OpenAIImageResultDecoder.Download = { error("Unexpected download") },
                       warn: (String) -> Unit = {}): LLMResponse = OpenAIImageResultDecoder.decode(JSONObject(json), base64, download, warn)

    @Test fun absentDataIsEmptyUnlessChoicesSignalsWrongRoute() {
        for (json in listOf("{}", """{"data":null}""", """{"data":7}"""))
            assertEquals(LLMResponse("", "end_turn", null), decode(json))
        for (json in listOf("""{"choices":null}""", """{"data":{},"choices":false}""")) {
            val error = try { decode(json); null } catch (e: LLMError.ProviderError) { e }
            assertEquals("[404] /images/generations not supported (got chat completions response)", error?.detail)
        }
        assertEquals(LLMResponse("", "end_turn", null), decode("""{"data":[],"choices":[]}"""))
    }

    @Test fun nonObjectItemsAreSkipped() {
        val result = decode("""{"data":[null,1,"x",[],{"revised_prompt":"kept"}]}""")
        assertEquals("kept", result.text); assertTrue(result.mediaAttachments.isEmpty())
    }

    @Test fun inlineDataWinsOverUrlAndMimeHintWinsOverSignature() {
        val result = decode("""{"data":[{"b64_json":"encoded","url":"unused","mime_type":"custom; x=1","revised_prompt":"revised"}]}""",
            base64 = { assertEquals("encoded", it); jpeg })
        assertEquals("revised", result.text); assertEquals("custom; x=1", result.mediaAttachments.single().mimeType)
        assertSame(jpeg, result.mediaAttachments.single().data)
    }

    @Test fun invalidInlineSkipsPromptButContinuesWithLaterItems() {
        val warnings = mutableListOf<String>()
        val result = decode("""{"data":[{"b64_json":"bad","url":"unused","revised_prompt":"discard"},{"revised_prompt":"keep"}]}""",
            base64 = { throw IllegalArgumentException("bad base64") }, warn = warnings::add)
        assertEquals("keep", result.text); assertTrue(result.mediaAttachments.isEmpty())
        assertEquals(listOf("[ModelUseRoute] images/generations b64 decode failed: bad base64"), warnings)
    }

    @Test fun otherInlineFailuresPropagate() {
        val expected = IllegalStateException("decoder unavailable")
        val caught = try { decode("""{"data":[{"b64_json":"x"}]}""", base64 = { throw expected }); null } catch (e: Exception) { e }
        assertSame(expected, caught)
    }

    @Test fun failedUrlKeepsPromptAndLaterItems() {
        val warnings = mutableListOf<String>()
        // A made-up signed address: the log line names the host and the path, not the signature, and the class of
        // the failure, not its message (which can repeat the address).
        val address = "https://images.stub.invalid/made-up.png?sig=made-up-signature"
        val result = decode("""{"data":[{"url":"$address","revised_prompt":"first"},{"revised_prompt":"second"}]}""",
            download = { throw java.io.IOException("offline at $address") }, warn = warnings::add)
        assertEquals("first\nsecond", result.text); assertTrue(result.mediaAttachments.isEmpty())
        assertEquals(listOf("[ModelUseRoute] failed to download image from https://images.stub.invalid/made-up.png?sig=•••: IOException: offline at https://images.stub.invalid/made-up.png?sig=•••"), warnings)
    }

    @Test fun emptyInlineIsAnAttachmentButEmptyOrAbsentDownloadBytesAreNot() {
        val result = decode("""{"data":[{"b64_json":"empty"},{"url":"empty"},{"url":"absent"}]}""",
            base64 = { byteArrayOf() }, download = { OpenAIImageResultDecoder.Download(if (it == "empty") byteArrayOf() else null, null) })
        assertEquals(1, result.mediaAttachments.size); assertEquals(0, result.mediaAttachments.single().data.size)
        assertEquals("image/png", result.mediaAttachments.single().mimeType)
    }

    @Test fun downloadMimeUsesHintThenRawHeaderThenSignature() {
        val result = decode("""{"data":[{"url":"header","mime_type":"hint"},{"url":"header"},{"url":"empty"},{"url":"absent"}]}""",
            download = { OpenAIImageResultDecoder.Download(jpeg, when (it) { "header" -> "image/custom; charset=x"; "empty" -> ""; else -> null }) })
        assertEquals(listOf("hint", "image/custom; charset=x", "", "image/jpeg"), result.mediaAttachments.map { it.mimeType })
    }

    @Test fun promptOrderingDuplicatesAndEmptyItemsArePreserved() {
        val result = decode("""{"data":[{"revised_prompt":"a"},{"revised_prompt":""},{"revised_prompt":"a"},{"revised_prompt":"b\nc"}]}""")
        assertEquals("a\na\nb\nc", result.text); assertNull(result.usage); assertEquals("end_turn", result.stopReason)
    }

    @Test fun safeStringCoercionKeepsNullAbsentAndNumbersAsStrings() {
        val decoded = mutableListOf<String>()
        val result = decode("""{"data":[{"b64_json":null,"url":null,"mime_type":null,"revised_prompt":null},{"b64_json":42,"mime_type":7,"revised_prompt":true}]}""",
            base64 = { decoded += it; jpeg })
        assertEquals(listOf("42"), decoded); assertEquals("7", result.mediaAttachments.single().mimeType)
        assertEquals("true", result.text)
    }

    @Test fun mimeSignatureRulesIncludeShortFallbackAndPermissiveRiff() {
        val cases = listOf(byteArrayOf() to "image/png", byteArrayOf(0xff.toByte(), 0xd8.toByte()) to "image/png",
            jpeg to "image/jpeg", "RIFFnot-webp".toByteArray() to "image/webp", "GIFx".toByteArray() to "image/gif",
            byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47) to "image/png", "unknown".toByteArray() to "image/png")
        for ((bytes, mime) in cases) assertEquals(mime, OpenAIImageResultDecoder.detectMime(bytes))
    }

    @Test fun largePayloadUsesTheSameHeaderAndIsNotModified() {
        val bytes = ByteArray(8 * 1024 * 1024) { 0x55 }
        jpeg.copyInto(bytes)
        assertEquals("image/jpeg", OpenAIImageResultDecoder.detectMime(bytes))
        assertEquals(0x55.toByte(), bytes.last()); assertArrayEquals(jpeg, bytes.copyOfRange(0, 4))
    }
}
