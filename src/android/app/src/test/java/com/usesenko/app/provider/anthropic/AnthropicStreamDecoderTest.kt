package com.usesenko.app.provider.anthropic

import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.LLMUsage
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AnthropicStreamDecoderTest {
    private class Harness {
        val chunks = mutableListOf<LLMStreamChunk>()
        val logs = mutableListOf<String>()
        val usages = mutableListOf<JSONObject>()
        val decoder = AnthropicStreamDecoder(
            usage = { usages += it; LLMUsage(it.optInt("input_tokens"), it.optInt("output_tokens")) },
            log = logs::add,
            emit = { chunks += it },
        )
        suspend fun accept(json: String) = decoder.accept(JSONObject(json))
    }
    private fun start(id: String = "id", name: String = "run") = JSONObject()
        .put("type", "content_block_start").put("content_block",
            JSONObject().put("type", "tool_use").put("id", id).put("name", name))
    private fun input(value: String) = JSONObject().put("type", "content_block_delta")
        .put("delta", JSONObject().put("type", "input_json_delta").put("partial_json", value))
    private fun stop() = JSONObject().put("type", "content_block_stop")

    @Test fun startPrecedesUsageAndRepeatedStartsAreRetained() = runBlocking {
        val h = Harness()
        repeat(2) { h.accept("""{"type":"message_start","message":{"usage":{"input_tokens":7}}}""") }
        assertEquals(listOf(LLMStreamChunk.Started, LLMStreamChunk.Usage(LLMUsage(7, 0)),
            LLMStreamChunk.Started, LLMStreamChunk.Usage(LLMUsage(7, 0))), h.chunks)
    }

    @Test fun usageConversionReceivesOriginalObject() = runBlocking {
        val h = Harness()
        val usage = JSONObject().put("output_tokens", 2)
        h.decoder.accept(JSONObject().put("type", "message_delta").put("usage", usage))
        assertSame(usage, h.usages.single())
        assertEquals(LLMStreamChunk.Finished(null), h.chunks.last())
    }

    @Test fun absentAndNullUsageDoNotInvokeConversion() = runBlocking {
        val h = Harness()
        h.accept("""{"type":"message_start"}""")
        h.accept("""{"type":"message_delta","usage":null}""")
        assertTrue(h.usages.isEmpty())
        assertEquals(listOf(LLMStreamChunk.Started, LLMStreamChunk.Finished(null)), h.chunks)
    }

    @Test fun deltaEmitsUsageBeforeFinishAndDoesNotAccumulateUsage() = runBlocking {
        val h = Harness()
        h.accept("""{"type":"message_start","message":{"usage":{"input_tokens":7}}}""")
        h.accept("""{"type":"message_delta","usage":{"output_tokens":3},"delta":{"stop_reason":"tool_use"}}""")
        assertEquals(LLMStreamChunk.Usage(LLMUsage(0, 3)), h.chunks[2])
        assertEquals(LLMStreamChunk.Finished("tool_use"), h.chunks[3])
    }

    @Test fun textAndThinkingSkipEmptyAndNullButKeepWhitespace() = runBlocking {
        val h = Harness()
        for (type in listOf("text_delta", "thinking_delta")) {
            val key = if (type == "text_delta") "text" else "thinking"
            for (value in listOf(JSONObject.NULL, "", " ")) {
                h.decoder.accept(JSONObject().put("type", "content_block_delta")
                    .put("delta", JSONObject().put("type", type).put(key, value)))
            }
        }
        assertEquals(listOf(LLMStreamChunk.Text(" "), LLMStreamChunk.ThinkingDelta(" ")), h.chunks)
    }

    @Test fun fragmentsAccumulateIntoOneToolAndCompletionResetsIt() = runBlocking {
        val h = Harness()
        h.decoder.accept(start())
        h.decoder.accept(input("""{"x":"""))
        h.decoder.accept(input("1}"))
        h.decoder.accept(stop())
        h.decoder.accept(stop())
        h.decoder.accept(input("ignored"))
        assertEquals(4, h.chunks.size)
        assertEquals(LLMStreamChunk.ToolInputDelta("id", """{"x":"""), h.chunks[1])
        assertEquals(LLMStreamChunk.ToolInputDelta("id", """{"x":1}"""), h.chunks[2])
        val call = h.chunks.last() as LLMStreamChunk.ToolCallComplete
        assertEquals("id", call.id)
        assertEquals("run", call.name)
        assertEquals(1, call.args.getInt("x"))
    }

    @Test fun inputWithoutToolAndEmptyInputAreIgnored() = runBlocking {
        val h = Harness()
        h.decoder.accept(input("orphan"))
        h.decoder.accept(start())
        h.decoder.accept(input(""))
        assertEquals(listOf(LLMStreamChunk.ToolUseStart("id", "run")), h.chunks)
        assertEquals(1, h.logs.size)
    }

    @Test fun initialInputIsNotMistakenForStreamedArguments() = runBlocking {
        val h = Harness()
        val event = start()
        event.getJSONObject("content_block").put("input", JSONObject().put("ignored", true))
        h.decoder.accept(event)
        h.decoder.accept(stop())
        assertEquals(0, (h.chunks.last() as LLMStreamChunk.ToolCallComplete).args.length())
    }

    @Test fun invalidEmptyAndNonObjectArgumentsDefaultToEmptyObject() = runBlocking {
        for (value in listOf("", "unfinished", "[]", "null")) {
            val h = Harness()
            h.decoder.accept(start())
            h.decoder.accept(input(value))
            h.decoder.accept(stop())
            assertEquals(0, (h.chunks.last() as LLMStreamChunk.ToolCallComplete).args.length())
        }
    }

    @Test fun newToolReplacesOldToolAndDoesNotCarryFragments() = runBlocking {
        val h = Harness()
        h.decoder.accept(start("old"))
        h.decoder.accept(input("broken"))
        h.decoder.accept(start("new"))
        h.decoder.accept(input("""{"ok":true}"""))
        h.decoder.accept(stop())
        val call = h.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single()
        assertEquals("new", call.id)
        assertTrue(call.args.getBoolean("ok"))
    }

    @Test fun nonToolBlockStartAndMessageStartDoNotClearActiveTool() = runBlocking {
        val h = Harness()
        h.decoder.accept(start())
        h.accept("""{"type":"content_block_start","content_block":{"type":"text"}}""")
        h.accept("""{"type":"message_start"}""")
        h.decoder.accept(input("{}"))
        h.decoder.accept(stop().put("index", 99))
        assertEquals("id", (h.chunks.last() as LLMStreamChunk.ToolCallComplete).id)
    }

    @Test fun missingIdAndNameRemainEmptyStrings() = runBlocking {
        val h = Harness()
        h.accept("""{"type":"content_block_start","content_block":{"type":"tool_use","id":null}}""")
        h.decoder.accept(stop())
        assertEquals(LLMStreamChunk.ToolUseStart("", ""), h.chunks.first())
        val call = h.chunks.last() as LLMStreamChunk.ToolCallComplete
        assertEquals("", call.id)
        assertEquals("", call.name)
    }

    @Test fun finishDoesNotFlushToolAndUnknownEventsDoNothing() = runBlocking {
        val h = Harness()
        h.decoder.accept(start())
        for (type in listOf("ping", "message_stop", "error", "signature_delta")) {
            h.decoder.accept(JSONObject().put("type", type))
        }
        h.accept("""{"type":"message_delta","delta":{"stop_reason":""}}""")
        assertEquals(listOf(LLMStreamChunk.ToolUseStart("id", "run"), LLMStreamChunk.Finished(null)), h.chunks)
        h.decoder.accept(stop())
        assertTrue(h.chunks.last() is LLMStreamChunk.ToolCallComplete)
    }

    @Test fun toolStateIsIsolatedBetweenResponses() = runBlocking {
        val first = Harness()
        val second = Harness()
        first.decoder.accept(start())
        second.decoder.accept(input("{}"))
        second.decoder.accept(stop())
        assertTrue(second.chunks.isEmpty())
    }

    @Test fun suspendedDeliveryKeepsUsageBehindStarted() = runBlocking {
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var usageCalls = 0
        val decoder = AnthropicStreamDecoder({ usageCalls++; LLMUsage(0, 0) }, {}) {
            if (it == LLMStreamChunk.Started) { entered.complete(Unit); release.await() }
        }
        val job = launch {
            decoder.accept(JSONObject("""{"type":"message_start","message":{"usage":{}}}"""))
        }
        entered.await()
        assertEquals(0, usageCalls)
        release.complete(Unit)
        job.join()
        assertEquals(1, usageCalls)
    }

    @Test fun consumerCancellationPropagatesWithoutLaterUsage() = runBlocking {
        val expected = CancellationException("stop")
        val decoder = AnthropicStreamDecoder({ error("must not parse usage") }, {}) { throw expected }
        val failure = runCatching {
            decoder.accept(JSONObject("""{"type":"message_start","message":{"usage":{}}}"""))
        }.exceptionOrNull()
        assertSame(expected, failure)
    }
}
