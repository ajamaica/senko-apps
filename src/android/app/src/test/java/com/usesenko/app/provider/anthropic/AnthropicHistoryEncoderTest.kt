package com.usesenko.app.provider.anthropic

import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AnthropicHistoryEncoderTest {
    private fun user(text: String = "", vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.USER, text, contentParts = parts.toList())
    private fun assistant(text: String = "", vararg parts: AgentContentPart) =
        LLMMessage(LLMMessage.Role.ASSISTANT, text, contentParts = parts.toList())
    private fun call(id: String) = AgentContentPart.ToolUse(id, "tool", JSONObject().put("x", 1))
    private fun result(id: String) = AgentContentPart.ToolResult(id, "tool", "answer")
    private fun encode(
        history: List<LLMMessage>,
        images: List<LLMMessage.ImagePart> = emptyList(),
        echo: Boolean = false,
        compress: (ByteArray) -> ByteArray = { it },
        dropped: (Int, Int) -> Unit = { _, _ -> },
        cache: () -> JSONObject = { JSONObject().put("type", "ephemeral") },
    ) = AnthropicHistoryEncoder(compress, { it.joinToString(",") }, cache, dropped)
        .encode(history, images, echo)
    private fun JSONArray.content(index: Int) = getJSONObject(index).getJSONArray("content")
    private fun JSONArray.types() = (0 until length()).map { getJSONObject(it).getString("type") }

    @Test fun orphanFilteringUsesOriginalIdsAndDoesNotMutateHistory() {
        val source = user("", result("a|b"), result("a-b"))
        val drops = mutableListOf<Pair<Int, Int>>()
        val output = encode(listOf(assistant("", call("a|b")), source), dropped = { i, n -> drops += i to n })
        assertEquals(2, source.contentParts.size)
        assertEquals(listOf(1 to 1), drops)
        assertEquals(1, output.content(1).length())
        assertEquals("a-b", output.content(1).getJSONObject(0).getString("tool_use_id"))
    }

    @Test fun emptyUserConsumesLiveIdsEvenThoughTheUserIsDropped() {
        val output = encode(listOf(assistant("", call("a")), user(), user("", result("a"))))
        assertEquals(1, output.length())
        assertEquals("assistant", output.getJSONObject(0).getString("role"))
    }

    @Test fun latestAssistantReplacesLiveIdsIncludingWhenAssistantIsEmpty() {
        val drops = mutableListOf<Int>()
        val output = encode(listOf(assistant("", call("a")), assistant(), user("", result("a"))),
            dropped = { _, count -> drops += count })
        assertEquals(listOf(1), drops)
        assertEquals(1, output.length())
    }

    @Test fun strippedPartsFallBackToTextAndMayReceiveLegacyImages() {
        val output = encode(listOf(user("fallback", result("missing"))),
            listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png")))
        assertEquals(listOf("image", "text"), output.content(0).types())
        assertEquals("fallback", output.content(0).getJSONObject(1).getString("text"))
    }

    @Test fun legacyImagesOnlyAttachToLastRetainedUserWithoutStructuredParts() {
        val images = listOf(LLMMessage.ImagePart(byteArrayOf(1), "image/png"))
        var calls = 0
        val output = encode(listOf(user("earlier"), assistant("reply"), user("", AgentContentPart.Text("last"))),
            images, compress = { calls++; it })
        assertEquals(0, calls)
        assertEquals(listOf("text"), output.content(0).types())
        val fallback = encode(listOf(user("earlier"), assistant("reply"), user("", result("orphan"))), images)
        assertEquals(listOf("image", "text"), fallback.content(0).types())
    }

    @Test fun singlePlainUserKeepsStringContentAndHasNoCacheMarker() {
        var cacheCalls = 0
        val output = encode(listOf(user("hello")), cache = { cacheCalls++; JSONObject() })
        assertEquals("hello", output.getJSONObject(0).get("content"))
        assertEquals(0, cacheCalls)
    }

    @Test fun singleAssistantKeepsOriginalBlockOrderButMultipleMessagesAreReordered() {
        val message = assistant("", call("a"), AgentContentPart.Text("after"))
        assertEquals(listOf("tool_use", "text"), encode(listOf(message)).content(0).types())
        assertEquals(listOf("text", "tool_use"), encode(listOf(user("hi"), message)).content(1).types())
    }

    @Test fun mergedAssistantBlocksHaveStableThinkingTextToolOrder() {
        val first = assistant("", call("a"), AgentContentPart.Text("one")).copy(reasoningContent = "first")
        val second = assistant("", call("b"), AgentContentPart.Text("two")).copy(reasoningContent = "second")
        val blocks = encode(listOf(first, second), echo = true).content(0)
        assertEquals(listOf("thinking", "thinking", "text", "text", "tool_use", "tool_use"), blocks.types())
        assertEquals("first", blocks.getJSONObject(0).getString("thinking"))
        assertEquals("second", blocks.getJSONObject(1).getString("thinking"))
        assertEquals("one", blocks.getJSONObject(2).getString("text"))
        assertEquals("two", blocks.getJSONObject(3).getString("text"))
        assertEquals("a", blocks.getJSONObject(4).getString("id"))
        assertEquals("b", blocks.getJSONObject(5).getString("id"))
    }

    @Test fun thinkingPlaceholderAppliesToStructuredAndPlainAssistantsOnly() {
        val output = encode(listOf(user("question"), assistant("plain"), user("next"),
            assistant("", call("a"))), echo = true)
        assertEquals(listOf("text"), output.content(0).types())
        assertEquals(listOf("thinking", "text"), output.content(1).types())
        assertEquals("", output.content(1).getJSONObject(0).getString("thinking"))
        assertEquals(listOf("thinking", "tool_use"), output.content(3).types())
    }

    @Test fun allImagePathsShareCompressionAndUseIdentityToSelectMime() {
        val bytes = byteArrayOf(1, 2)
        val history = listOf(
            assistant("", call("a")),
            user("", AgentContentPart.ImageData(bytes, "image/webp"),
                result("a").copy(imageData = bytes, imageMimeType = "image/gif")),
            assistant("reply"), user("last"),
        )
        val inputs = mutableListOf<ByteArray>()
        val output = encode(history, listOf(LLMMessage.ImagePart(bytes, "image/png")), compress = {
            inputs += it
            if (inputs.size == 2) it.copyOf() else it
        })
        assertEquals(3, inputs.size); inputs.forEach { assertSame(bytes, it) }
        assertEquals("image/webp", output.content(1).getJSONObject(0).getJSONObject("source").getString("media_type"))
        assertEquals("image/jpeg", output.content(1).getJSONObject(1).getJSONArray("content")
            .getJSONObject(1).getJSONObject("source").getString("media_type"))
        assertEquals("image/png", output.content(3).getJSONObject(0).getJSONObject("source").getString("media_type"))
    }

    @Test fun incompleteToolResultImageIsIgnoredAndErrorFlagIsConditional() {
        val output = encode(listOf(assistant("", call("a"), call("b")), user("",
            result("a").copy(imageData = byteArrayOf(1)),
            result("b").copy(imageMimeType = "image/png", isError = true))),
            compress = { error("Incomplete image must not be encoded") })
        val blocks = output.content(1)
        assertFalse(blocks.getJSONObject(0).has("is_error"))
        assertTrue(blocks.getJSONObject(1).getBoolean("is_error"))
        assertEquals(1, blocks.getJSONObject(0).getJSONArray("content").length())
    }

    @Test fun onlyLastTwoMergedUserTurnsGetFreshCacheObjects() {
        val output = encode(listOf(user("a"), user("b"), assistant("c"), user("d"),
            assistant("e"), user("f")), cache = { JSONObject().put("type", "ephemeral").put("ttl", "1h") })
        assertEquals(5, output.length())
        assertFalse(output.content(0).getJSONObject(1).has("cache_control"))
        val older = output.content(2).getJSONObject(0).getJSONObject("cache_control")
        val newer = output.content(4).getJSONObject(0).getJSONObject("cache_control")
        assertNotSame(older, newer); assertEquals("1h", older.getString("ttl"))
        newer.put("ttl", "changed"); assertEquals("1h", older.getString("ttl"))
    }

    @Test fun toolInputRemainsTheOriginalObjectWithoutMutatingIt() {
        val tool = call("id")
        val output = encode(listOf(assistant("", tool)))
        assertSame(tool.input, output.content(0).getJSONObject(0).getJSONObject("input"))
        assertEquals(1, tool.input.length())
    }

    @Test fun compressionFailurePropagatesAndStopsLaterImages() {
        val expected = IllegalStateException("compression unavailable")
        var calls = 0
        val caught = try {
            encode(listOf(user("text")), List(3) { LLMMessage.ImagePart(byteArrayOf(1), "image/png") },
                compress = { calls++; throw expected })
            null
        } catch (e: Exception) { e }
        assertSame(expected, caught); assertEquals(1, calls)
    }

    @Test fun reusedEncoderDoesNotRetainToolIdsOrMutateEarlierPayload() {
        val encoder = AnthropicHistoryEncoder({ it }, { "encoded" }, { JSONObject() }, { _, _ -> })
        val first = encoder.encode(listOf(assistant("", call("a")), user("", result("a"))), emptyList(), false)
        val before = first.toString()
        assertEquals(0, encoder.encode(listOf(user("", result("a"))), emptyList(), true).length())
        assertEquals(before, first.toString())
    }
}
