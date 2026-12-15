package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

/**
 * Pins the thinking part of the Chat Completions body for a matrix of model × endpoint × level.
 * A failure means the wire format changed: justify each difference, do not paste new output.
 */
class ThinkingWireGoldenSnapshotTest {

    private lateinit var server: MockWebServer

    @Before fun start() {
        server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) = MockResponse().setResponseCode(200)
                .setHeader("Content-Type", "application/json")
                .setBody("""{"choices":[{"index":0,"message":{"role":"assistant","content":"ok"},"finish_reason":"stop"}]}""")
        }
        server.start()
    }

    @After fun stop() = server.shutdown()

    private val watched = listOf("reasoning_effort", "reasoning", "thinking", "enable_thinking", "thinking_budget", "extra_body")
    private val levels = ThinkingLevel.values().toList()

    private class Case(
        val label: String,
        val modelId: String,
        val reasoning: Boolean?,
        val efforts: List<String>?,
        val path: String,
        val maxTokens: Int,
        /** Seven cells, OFF through ULTRA, in the short notation decoded by [expected]. */
        val row: String,
    )

    private val v1 = "/v1"
    private val openRouter = "/openrouter.ai/api/v1"
    private val ark = "/ark.volces.com/api/v3"

    private val cases = listOf(
        Case("A openai-gpt5", "gpt-5.3", true, listOf("none", "low", "medium", "high", "xhigh"), v1, 8192, "- re:low re:medium re:high re:xhigh re:xhigh re:xhigh"),
        Case("B openai-o3", "o3-mini", true, null, v1, 8192, "- re:low re:medium re:high re:xhigh re:xhigh re:xhigh"),
        Case("C gpt4o", "gpt-4o", false, null, v1, 8192, "- - - - - - -"),
        Case("D openrouter", "anthropic/claude-sonnet-4-6", true, listOf("low", "medium", "high"), openRouter, 8192, "- or:low or:medium or:high or:high or:high or:high"),
        Case("E qwen", "qwen3-32b", true, null, v1, 16384, "- qw:4096 qw:14336 qw:14336 qw:14336 qw:14336 qw:14336"),
        Case("F qwen tiny", "qwen3-32b", true, null, v1, 1, "- qw0 qw0 qw0 qw0 qw0 qw0"),
        Case("G deepseek-v4", "deepseek-v4-pro", true, listOf("high", "max"), v1, 8192, "ds:off ds:high ds:high ds:high ds:high ds:max ds:max"),
        Case("H deepseek-v4 ark", "deepseek-v4-pro", true, listOf("high", "max"), ark, 8192, "re:minimal re:high re:high re:high re:high re:max re:max"),
        Case("I glm declared", "glm-5.2", true, listOf("high", "max"), v1, 8192, "- re:high re:high re:high re:high re:max re:max"),
        Case("J glm undeclared", "glm-4.5-air", null, null, v1, 8192, "- - - - - - -"),
        Case("K mimo", "mimo-v2.5", true, null, v1, 8192, "- re:low re:medium re:high re:high re:high re:high"),
        Case("L agnes", "agnes-1", true, null, v1, 8192, "- re:low re:medium re:high re:high re:high re:high"),
        Case("M seed ark", "seed-1.6", true, null, ark, 8192, "re:minimal re:low re:medium re:high re:high re:high re:high"),
        Case("N generic", "some-relay-model", true, null, v1, 8192, "- re:low re:medium re:high re:xhigh re:xhigh re:xhigh"),
        Case("O sparse", "vendor-x", true, listOf("high", "max"), v1, 8192, "- re:high re:high re:high re:high re:max re:max"),
        Case("P mistral", "mistral-large-latest", true, listOf("low", "high"), "/mistral.ai/v1", 8192, "- - - - - - -"),
        Case("Q venice deepseek", "deepseek-v4-flash", true, listOf("low", "high", "max"), "/api.venice.ai/api/v1", 8192, "- re:low re:low re:high re:high re:max re:max"),
        Case("R qwen ark", "qwen3-32b", true, null, ark, 8192, "- qw:4096 qw:6144 qw:6144 qw:6144 qw:6144 qw:6144"),
        Case("S gpt5 dashscope", "gpt-5.3", true, listOf("low", "high"), "/dashscope.aliyuncs.com/compatible-mode/v1", 8192, "- re:low re:medium re:high re:high re:high re:high"),
        Case("T mimo ark", "mimo-v2.5", true, null, ark, 8192, "- re:low re:medium re:high re:high re:high re:high"),
        Case("U qwen openrouter", "qwen3-32b", true, null, openRouter, 8192, "- or:low or:medium or:high or:xhigh or:xhigh or:xhigh"),
        Case("V deepseek-v4 openrouter", "deepseek-v4-pro", true, listOf("high", "max"), openRouter, 8192, "- or:low or:medium or:high or:xhigh or:max or:max"),
    )

    /** Decodes one cell of the notation into the watched part of the body. */
    private fun expected(cell: String): JSONObject {
        val (kind, arg) = cell.split(":").let { it[0] to it.getOrNull(1) }
        return when (kind) {
            "-" -> JSONObject()
            "re" -> JSONObject().put("reasoning_effort", arg)
            "or" -> JSONObject().put("reasoning", JSONObject().put("effort", arg))
            "ds" -> if (arg == "off") JSONObject().put("thinking", JSONObject().put("type", "disabled"))
                else JSONObject().put("thinking", JSONObject().put("type", "enabled")).put("reasoning_effort", arg)
            "qw" -> {
                val budget = arg!!.toInt()
                JSONObject().put("enable_thinking", true).put("thinking_budget", budget)
                    .put("extra_body", JSONObject().put("enable_thinking", true).put("thinking_budget", budget))
            }
            "qw0" -> JSONObject().put("enable_thinking", true).put("extra_body", JSONObject().put("enable_thinking", true))
            else -> error("unknown cell $cell")
        }
    }

    private fun canonical(value: Any?): Any? = when (value) {
        null, JSONObject.NULL -> null
        is JSONObject -> value.keys().asSequence().associateWith { canonical(value.get(it)) }.toSortedMap()
        is JSONArray -> (0 until value.length()).map { canonical(value.get(it)) }
        is Boolean, is String -> value
        is Number -> if (value.toDouble() % 1.0 == 0.0) value.toLong() else value.toDouble()
        else -> value.toString()
    }

    private fun capture(case: Case, level: ThinkingLevel): JSONObject {
        while (server.takeRequest(0, TimeUnit.MILLISECONDS) != null) Unit
        val model = LLMModel(id = case.modelId, displayName = case.modelId, provider = "Golden",
            supportsReasoning = case.reasoning, reasoningEffortValues = case.efforts)
        val provider = OpenAIProvider(apiKey = "test-key", model = model, basePath = server.url(case.path).toString().trimEnd('/'))
        runBlocking {
            runCatching {
                provider.sendMessageClamped(listOf(LLMMessage(LLMMessage.Role.USER, "q")), null, case.maxTokens,
                    null, emptyList(), emptyList(), level)
            }
        }
        val body = JSONObject((server.takeRequest(5, TimeUnit.SECONDS) ?: error("no request for ${case.label}")).body.readUtf8())
        return JSONObject().also { kept -> watched.filter(body::has).forEach { kept.put(it, body.get(it)) } }
    }

    @Test
    fun `thinking fields on the wire match the recorded matrix`() {
        val mismatches = mutableListOf<String>()
        var cells = 0
        for (case in cases) {
            val row = case.row.split(" ")
            assertEquals(case.label, levels.size, row.size)
            levels.forEachIndexed { index, level ->
                cells++
                val want = canonical(expected(row[index]))
                val got = canonical(capture(case, level))
                if (want != got) mismatches += "${case.label} @ $level: expected $want, got $got"
            }
        }
        assertEquals(154, cells)
        assertTrue(
            "The thinking wire format changed. Do not paste new output without a reason for every cell:\n" +
                mismatches.joinToString("\n"),
            mismatches.isEmpty(),
        )
    }
}
