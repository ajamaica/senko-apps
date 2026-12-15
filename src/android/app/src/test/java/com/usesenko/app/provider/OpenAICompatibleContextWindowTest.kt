package com.usesenko.app.provider

import com.usesenko.app.provider.openai.OpenAIModelsApi
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test

/**
 * An OpenAI-compatible server that reports its loaded context size must not
 * be treated as a 128K-window model. A llama.cpp-style server listed its model
 * with `meta.n_ctx` 32768; Senko kept the unknown-id default and asked for
 * 16384 output tokens on top of a 17K prompt, which the server refused with
 * "prompt (17227 tokens) + max tokens (16384) exceeds the context (32768)".
 */
class OpenAICompatibleContextWindowTest {

    private lateinit var server: MockWebServer

    @Before
    fun setUp() {
        server = MockWebServer()
        server.start()
    }

    @After
    fun tearDown() {
        server.shutdown()
    }

    private fun base(): String = server.url("/v1").toString().trimEnd('/')

    private fun fetch() = runBlocking { OpenAIModelsApi.fetchModels("test-key", base()) }

    @Test
    fun readsTheServerReportedContextSizeInItsCommonSpellings() {
        server.enqueue(
            MockResponse().setBody(
                """{"data":[
                  {"id":"llamacpp","meta":{"n_ctx":32768}},
                  {"id":"llamacpp-train","meta":{"n_ctx_train":40960}},
                  {"id":"router","context_length":200000,"top_provider":{"max_completion_tokens":8192}},
                  {"id":"vllm","max_model_len":65536},
                  {"id":"generic","context_window":16384,"max_completion_tokens":2048},
                  {"id":"plain"}
                ]}""",
            ),
        )
        val models = fetch().associateBy { it.id }
        assertEquals(32768, models.getValue("llamacpp").contextWindow)
        assertEquals(40960, models.getValue("llamacpp-train").contextWindow)
        assertEquals(200000, models.getValue("router").contextWindow)
        assertEquals(8192, models.getValue("router").maxOutputTokens)
        assertEquals(65536, models.getValue("vllm").contextWindow)
        assertEquals(16384, models.getValue("generic").contextWindow)
        assertEquals(2048, models.getValue("generic").maxOutputTokens)
        assertEquals(null, models.getValue("plain").contextWindow)
        assertEquals(null, models.getValue("plain").maxOutputTokens)
    }

    @Test
    fun theLoadedSizeWinsOverTheTrainingSizeAndZeroIsIgnored() {
        server.enqueue(
            MockResponse().setBody(
                """{"data":[
                  {"id":"both","meta":{"n_ctx":32768,"n_ctx_train":131072}},
                  {"id":"zero","context_length":0,"meta":{"n_ctx":0}}
                ]}""",
            ),
        )
        val models = fetch().associateBy { it.id }
        assertEquals(32768, models.getValue("both").contextWindow)
        assertEquals(null, models.getValue("zero").contextWindow)
    }
}
