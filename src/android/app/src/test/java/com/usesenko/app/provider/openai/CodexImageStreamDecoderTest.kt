package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMStreamChunk
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.BufferedReader
import java.io.StringReader
import java.io.IOException

class CodexImageStreamDecoderTest {
    private class Trace {
        val chunks = mutableListOf<LLMStreamChunk>()
        val decoded = mutableListOf<String>()
        val decoder = CodexImageStreamDecoder({
            decoded += it
            when (it) { "bad" -> throw IllegalArgumentException("invalid"); "empty" -> byteArrayOf(); else -> it.toByteArray() }
        }, { "image/test" }, chunks::add)
        fun run(vararg events: String) = decoder.consume(StringReader(events.joinToString("\n") { "data:$it" }).buffered())
        fun failure(vararg events: String): String {
            val caught = try { run(*events); null } catch (e: LLMError.ProviderError) { e }
            return caught?.detail ?: error("Expected ProviderError")
        }
    }
    private fun item(result: String? = null, status: String? = null): String = JSONObject()
        .put("type", "response.output_item.done").put("item", JSONObject().put("type", "image_generation_call")
            .put("result", result).put("status", status)).toString()
    private fun text(text: String): String = JSONObject().put("type", "response.output_text.delta").put("delta", text).toString()
    private fun completed(result: String) = """{"type":"response.completed","response":{"output":[{"type":"image_generation_call","result":"$result"}]}}"""

    @Test fun eofEmitsImageThenFinishedWithOneDecode() {
        val t = Trace(); t.run(item("image"))
        assertEquals(listOf("image"), t.decoded)
        assertEquals(listOf("MediaAttachment", "Finished"), t.chunks.map { it.javaClass.simpleName })
        assertEquals("end_turn", (t.chunks.last() as LLMStreamChunk.Finished).stopReason)
        val media = (t.chunks.first() as LLMStreamChunk.MediaAttachment).attachment
        assertArrayEquals("image".toByteArray(), media.data); assertEquals("image/test", media.mimeType)
    }

    @Test fun readerAcceptsBothDataSpellingsSkipsInvalidJsonAndStopsAtExactDone() {
        val reader = StringReader("event: message\ndata:not-json\ndata: ${item("first")}\ndata:${item("last")}\ndata: [DONE]\ndata:${item("unread")}\n").buffered()
        val t = Trace(); t.decoder.consume(reader)
        assertEquals(listOf("last"), t.decoded); assertEquals("data:${item("unread")}", reader.readLine())
    }

    @Test fun extraSpaceBeforeDoneIsNotATerminator() {
        val t = Trace(); t.decoder.consume(StringReader("data:  [DONE]\ndata:${item("kept")}\n").buffered())
        assertEquals(listOf("kept"), t.decoded)
    }

    @Test fun completedFallbackScansAllItemsAndLastImageWins() {
        val t = Trace(); t.run("""{"type":"response.completed","response":{"output":[null,7,{"type":"image_generation_call","result":"first"},{"type":"image_generation_call","result":"last"}]}}""")
        assertEquals(listOf("last"), t.decoded)
    }

    @Test fun capturedImageSuppressesCompletedFallbackIncludingFailureText() {
        val t = Trace(); t.run(item("original"), completed("replacement"))
        assertEquals(listOf("original"), t.decoded)
        val empty = Trace()
        assertEquals("No image data in Codex response", empty.failure(item("empty"),
            """{"type":"response.completed","response":{"output":[{"type":"message","text":"refusal"},{"type":"image_generation_call","result":"replacement"}]}}"""))
    }

    @Test fun emptyAndNullResultsNeverEraseCapturedImage() {
        val t = Trace(); t.run(item("first"), item(""), item(null))
        assertEquals(listOf("first"), t.decoded)
    }

    @Test fun successfulImageWinsOverStickyFailureAndRefusal() {
        val t = Trace(); t.run(item(status = "failed"), text("no"), item("image", "completed"))
        assertEquals(2, t.chunks.size)
        assertEquals("Image generation was rejected by the safety system.", Trace().failure(item(status = "failed"), item(status = "completed")))
    }

    @Test fun messageContentUsesLastTextTypedPartAndDoesNotFallBackFromEmptyArray() {
        val t = Trace()
        val message = """{"type":"response.output_item.done","item":{"type":"message","text":"ignored","content":[null,{"type":"other","text":"ignored"},{"type":"output_text","text":"first"},{"type":"custom_text_fragment","text":"last"}]}}"""
        assertEquals("Image generation was rejected by the safety system: last", t.failure(message))
        assertEquals("No image data in Codex response", Trace().failure("""{"type":"response.output_item.done","item":{"type":"message","content":[],"text":"ignored"}}"""))
    }

    @Test fun directItemTextIsUsedWhenContentIsNotAnArray() {
        assertEquals("Image generation was rejected by the safety system: direct", Trace().failure(
            """{"type":"response.output_item.done","item":{"type":"output_text","content":3,"text":"direct"}}"""))
    }

    @Test fun textFieldReplacesWhileDeltaAppendsAndWhitespaceReasonUsesPeriod() {
        val t = Trace()
        assertEquals("Image generation was rejected by the safety system: replacement-tail", t.failure(text("old"),
            """{"type":"response.output_text.done","text":"replacement","delta":"ignored"}""", text("-tail")))
        assertEquals("Image generation was rejected by the safety system.", Trace().failure(text(" \n\t")))
    }

    @Test fun explicitErrorsPreferNestedDetailAndPreemptCapturedImage() {
        val t = Trace()
        assertEquals("nested", t.failure(item("image"), """{"type":"response.failed","response":{"error":{"message":"nested"}},"error":{"message":"outer"}}"""))
        assertTrue(t.decoded.isEmpty()); assertTrue(t.chunks.isEmpty())
        assertEquals("outer", Trace().failure("""{"type":"error","response":{"error":{"message":""}},"error":{"message":"outer"}}"""))
        assertEquals("Codex image generation failed", Trace().failure("""{"type":"error","error":{"message":null}}"""))
    }

    @Test fun decodeErrorsAreWrappedButMimeFailuresPropagate() {
        assertEquals("Failed to decode generated image: invalid", Trace().failure(item("bad")))
        val expected = IllegalStateException("mime unavailable")
        val decoder = CodexImageStreamDecoder({ byteArrayOf(1) }, { throw expected }, { fail("Unexpected chunk") })
        val caught = try { decoder.consume(StringReader("data:${item("image")}\n").buffered()); null } catch (e: Exception) { e }
        assertSame(expected, caught)
    }

    @Test fun emptyDecodedImageFallsThroughToRefusalOrNoImage() {
        assertEquals("No image data in Codex response", Trace().failure(item("empty")))
        assertEquals("Image generation was rejected by the safety system: reason", Trace().failure(text("reason"), item("empty")))
    }

    @Test fun readerFailurePreventsDecodeEvenAfterAnImageItem() {
        val t = Trace(); val expected = IOException("read failed")
        val reader = object : BufferedReader(StringReader("")) {
            var count = 0
            override fun readLine(): String { if (count++ == 0) return "data:${item("image")}"; throw expected }
        }
        val caught = try { t.decoder.consume(reader); null } catch (e: Exception) { e }
        assertSame(expected, caught); assertTrue(t.decoded.isEmpty()); assertTrue(t.chunks.isEmpty())
    }

    @Test fun emissionFailureStopsBeforeFinished() {
        val expected = IllegalStateException("observer failed"); val chunks = mutableListOf<LLMStreamChunk>()
        val decoder = CodexImageStreamDecoder({ byteArrayOf(1) }, { "image/test" }, { chunks += it; throw expected })
        val caught = try { decoder.consume(StringReader("data:${item("image")}\n").buffered()); null } catch (e: Exception) { e }
        assertSame(expected, caught); assertEquals(1, chunks.size); assertTrue(chunks.single() is LLMStreamChunk.MediaAttachment)
    }

    @Test fun revisedPromptAndUnrecognizedEventsHaveNoOutputEffect() {
        val t = Trace()
        assertEquals("No image data in Codex response", t.failure(
            """{"type":"response.output_item.added","item":{"type":"image_generation_call","result":"ignored"}}""",
            """{"type":"response.output_item.done","item":{"type":"image_generation_call","revised_prompt":"unused"}}"""))
        assertTrue(t.decoded.isEmpty())
    }

    @Test fun largeRefusalRetainsEveryDeltaWithoutEmittingTextChunks() {
        val t = Trace(); val deltas = List(10000) { "part$it;" }
        assertEquals("Image generation was rejected by the safety system: " + deltas.joinToString(""),
            t.failure(*deltas.map(::text).toTypedArray()))
        assertTrue(t.chunks.isEmpty())
    }

    @Test fun decoderLeavesReaderOwnershipWithCaller() {
        var closed = false
        val reader = object : BufferedReader(StringReader("data:${item("image")}\n")) {
            override fun close() { closed = true; super.close() }
        }
        Trace().decoder.consume(reader); assertFalse(closed)
        reader.close(); assertTrue(closed)
    }
}
