package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMStreamChunk
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class ResponsesStreamDecoderTest {
    private class Trace {
        val events = mutableListOf<ResponsesStreamDecoder.Event>()
        val decoder = ResponsesStreamDecoder { events += it }
        val chunks get() = events.filterIsInstance<ResponsesStreamDecoder.Event.Chunk>().map { it.value }
        suspend fun accept(json: String, usable: Boolean = false) = decoder.accept(JSONObject(json), usable)
        suspend fun add(item: String = "a", call: String = "c", name: String = "lookup") = accept(
            """{"type":"response.output_item.added","item":{"type":"function_call","id":"$item","call_id":"$call","name":"$name","arguments":"ignored"}}""")
        suspend fun delta(item: String = "a", args: String) = decoder.accept(JSONObject()
            .put("type", "response.function_call_arguments.delta").put("item_id", item).put("delta", args), false)
    }

    @Test fun reasoningVariantsShareOneNoticeAndNeverPersistReasoning() = runBlocking {
        val t = Trace()
        for ((type, value) in listOf("text" to "", "summary_text" to "why", "text" to "more"))
            t.accept("""{"type":"response.reasoning_$type.delta","delta":"$value"}""")
        t.decoder.finishInput()
        assertEquals(1, t.events.filterIsInstance<ResponsesStreamDecoder.Event.FirstReasoning>().size)
        assertEquals(listOf(LLMStreamChunk.ThinkingDelta("why"), LLMStreamChunk.ThinkingDelta("more")), t.chunks)
    }

    @Test fun textRetainsJsonCoercionAndIgnoresDonePayload() = runBlocking {
        val t = Trace()
        t.accept("""{"type":"response.output_text.delta","delta":42}""")
        t.accept("""{"type":"response.output_text.delta","delta":null}""")
        t.accept("""{"type":"response.output_text.done","text":"not repeated"}""")
        assertEquals(listOf(LLMStreamChunk.Text("42")), t.chunks)
    }

    @Test fun argumentsAccumulateAndDoneOverridesWithAuthoritativeValue() = runBlocking {
        val t = Trace(); t.add(); t.delta(args = "{\"x\":"); t.delta(args = "1}")
        t.accept("""{"type":"response.output_item.done","item":{"type":"function_call","id":"a","call_id":"ignored","name":"ignored","arguments":"{\"x\":2}"}}""")
        t.decoder.finishInput()
        assertEquals(listOf("{\"x\":", "{\"x\":1}"), t.chunks.filterIsInstance<LLMStreamChunk.ToolInputDelta>().map { it.accumulated })
        val done = t.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single()
        assertEquals("c|a", done.id); assertEquals("lookup", done.name); assertEquals(2, done.args.getInt("x"))
    }

    @Test fun duplicateAddResetsArgumentsAndRetainsInsertionOrder() = runBlocking {
        val t = Trace(); t.add(); t.delta(args = "{\"old\":1}"); t.add("b", "b"); t.add(call = "replacement")
        t.decoder.finishInput()
        val done = t.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>()
        assertEquals(listOf("replacement|a", "b|b"), done.map { it.id })
        assertEquals(0, done.first().args.length()); assertEquals(3, t.chunks.filterIsInstance<LLMStreamChunk.ToolUseStart>().size)
    }

    @Test fun incompleteIdsAndNonFunctionItemsNeverCreateCalls() = runBlocking {
        val t = Trace(); t.add(item = ""); t.add(call = ""); t.add(name = "")
        t.accept("""{"type":"response.output_item.added","item":{"type":"message","id":"a","call_id":"c","name":"n"}}""")
        t.accept("""{"type":"response.output_item.added","item":7}""")
        t.decoder.finishInput(); assertTrue(t.events.isEmpty())
    }

    @Test fun unknownArgumentWarnsEvenWhenEmptyAndUnknownDoneIsIgnored() = runBlocking {
        val t = Trace(); t.delta(args = "")
        t.accept("""{"type":"response.output_item.done","item":{"type":"function_call","id":"a"}}""")
        assertEquals(listOf(ResponsesStreamDecoder.Event.UnknownTool("a")), t.events)
    }

    @Test fun doneUsesBufferOnlyWhenArgumentsAbsent() = runBlocking {
        val t = Trace(); t.add(); t.delta(args = "{\"ok\":true}")
        t.accept("""{"type":"response.output_item.done","item":{"type":"function_call","id":"a"}}""")
        t.add("b", "b"); t.delta("b", "{\"ok\":true}")
        t.accept("""{"type":"response.output_item.done","item":{"type":"function_call","id":"b","arguments":"[]"}}""")
        val done = t.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>()
        assertTrue(done[0].args.getBoolean("ok")); assertEquals(0, done[1].args.length())
    }

    @Test fun drainIsIdempotentWithPartialArguments() = runBlocking {
        val t = Trace(); t.add(); t.delta(args = "{"); t.decoder.finishInput(); t.decoder.finishInput()
        assertEquals(0, t.chunks.filterIsInstance<LLMStreamChunk.ToolCallComplete>().single().args.length())
        assertEquals(listOf(ResponsesStreamDecoder.Event.DrainingTool("c|a", "lookup", 1)),
            t.events.filterIsInstance<ResponsesStreamDecoder.Event.DrainingTool>())
    }

    @Test fun completedUsesPendingOrReportedToolsBeforeStatus() = runBlocking {
        val t = Trace(); t.add()
        t.accept("""{"type":"response.completed","response":{"status":"failed"}}""")
        t.decoder.finishInput()
        t.accept("""{"type":"response.completed","response":{"status":"completed","output":[null,3,{"type":"function_call"}]}}""")
        t.accept("""{"type":"response.completed","response":{"status":"completed"}}""")
        val all = t.events.filterIsInstance<ResponsesStreamDecoder.Event.Completed>()
        assertEquals(listOf("tool_use", "tool_use", "stop"), all.map { it.reason })
        assertEquals(listOf(true, false, false), all.map { it.first })
    }

    @Test fun missingResponseAndStatusDifferAndUsageFollowsCompletion() = runBlocking {
        val t = Trace()
        t.accept("""{"type":"response.completed"}""")
        t.accept("""{"type":"response.completed","response":{}}""")
        t.accept("""{"type":"response.completed","response":{"status":"custom","service_tier":"priority","usage":{"input_tokens":7}}}""")
        val all = t.events.filterIsInstance<ResponsesStreamDecoder.Event.Completed>()
        assertEquals(listOf(null, "", "custom"), all.map { it.reason }); assertEquals("priority", all.last().tier)
        assertTrue(t.events.last() is ResponsesStreamDecoder.Event.Usage)
    }

    @Test fun failedClassifiesTransientCodesAndKeepsDetail() = runBlocking {
        for (code in listOf("server_error", "rate_limit_exceeded", "invalid_request", "")) {
            val e = try {
                Trace().accept("""{"type":"response.failed","response":{"error":{"code":"$code","message":"detail"}}}"""); null
            } catch (e: Exception) { e }
            if (code in listOf("server_error", "rate_limit_exceeded")) assertTrue(e is LLMError.TransientError)
            else assertTrue(e is LLMError.ProviderError)
            assertEquals("[${code.ifEmpty { "unknown" }}] detail", when (e) {
                is LLMError.TransientError -> e.detail
                is LLMError.ProviderError -> e.detail
                else -> fail("Missing classified error")
            })
        }
    }

    @Test fun incompleteKeepsUsableOutputAndStopsWithoutUsage() = runBlocking {
        val t = Trace()
        assertTrue(t.accept("""{"type":"response.incomplete","response":{"incomplete_details":{"reason":"content_filter"},"usage":{}}}""", true))
        assertEquals(listOf(ResponsesStreamDecoder.Event.Incomplete("content_filter", true)), t.events)
    }

    @Test fun emptyIncompleteHasBudgetGuidanceOnlyForTokenExhaustion() = runBlocking {
        for (reason in listOf("max_output_tokens", "content_filter", "")) {
            val e = try {
                Trace().accept("""{"type":"response.incomplete","response":{"incomplete_details":{"reason":"$reason"}}}"""); null
            } catch (e: Exception) { e }
            assertTrue(e is LLMError.ProviderError)
            assertEquals(reason == "max_output_tokens", e!!.message!!.contains("lowering Deep Thinking"))
            assertTrue(e.message!!.contains("reason: ${reason.ifEmpty { "unknown" }}"))
        }
    }

    @Test fun callbackFailureStopsBeforeLaterUsage() = runBlocking {
        val events = mutableListOf<ResponsesStreamDecoder.Event>()
        val expected = IllegalStateException("cancelled observer")
        val decoder = ResponsesStreamDecoder { events += it; throw expected }
        val caught = try {
            decoder.accept(JSONObject("""{"type":"response.completed","response":{"usage":{}}}"""), false); null
        } catch (e: Exception) { e }
        assertSame(expected, caught); assertEquals(1, events.size)
    }
}
