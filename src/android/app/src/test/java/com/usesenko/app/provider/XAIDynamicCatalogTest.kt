package com.usesenko.app.provider

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderModelRefresh
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.TimeUnit

/** Drives the app's real xAI refresh: live `/models` list first, built-in Grok list when that is empty. */
class XAIDynamicCatalogTest {

    private lateinit var server: MockWebServer

    @Before fun start() { server = MockWebServer().apply { start() } }
    @After fun stop() = server.shutdown()

    private fun refresh(): List<LLMModel> {
        val published = mutableMapOf<String, List<LLMModel>>()
        val instance = ProviderInstance(
            id = "xai-test", label = "xAI", providerType = ProviderType.xAI, credentialType = ProviderCredential.apiKey,
            customBaseURL = server.url("/v1").toString().trimEnd('/'),
        )
        val refresher = ProviderModelRefresh(
            managedId = "managed",
            managed = {},
            key = { "test-key" },
            refreshToken = { null },
            saveKey = { _, _ -> },
            replace = { id, models -> published[id] = models },
            // Live and Grok catalogs stay the app's own; only the network-backed registry is stubbed.
            catalogs = ProviderModelRefresh.Catalogs(registry = { emptyList() }),
        )
        runBlocking { refresher.refresh(instance) }
        return published["xai-test"].orEmpty()
    }

    private fun modelList(vararg ids: String) = JSONObject().put("object", "list").put("data", JSONArray().apply {
        ids.forEach { put(JSONObject().put("id", it).put("object", "model").put("owned_by", "xai")) }
    }).toString()

    @Test
    fun `a live list surfaces ids the app does not know yet`() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody(modelList("grok-9.9-unreleased", "grok-4.6")))
        val ids = refresh().map { it.id }
        assertTrue(ids.isNotEmpty())
        assertTrue(ids.toString(), "grok-9.9-unreleased" in ids)
    }

    @Test
    fun `the live list is read from the models route under the base`() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody(modelList("grok-4.6")))
        refresh()
        assertEquals("/v1/models", server.takeRequest(5, TimeUnit.SECONDS)!!.path)
    }

    @Test
    fun `an http failure falls back to the built-in grok list`() {
        server.enqueue(MockResponse().setResponseCode(401).setBody("""{"error":"nope"}"""))
        val ids = refresh().map { it.id }
        assertTrue(ids.isNotEmpty())
        assertTrue("grok-4.6" in ids)
        assertTrue(ids.none { it.startsWith("gpt-") })
    }

    @Test
    fun `an unreadable body also falls back`() {
        server.enqueue(MockResponse().setHeader("Content-Type", "application/json").setBody("not json at all"))
        val models = refresh()
        assertTrue(models.isNotEmpty())
        assertTrue(models.any { it.provider == "xAI" })
    }

    @Test
    fun `the built-in list includes grok 4_6 with no duplicate ids`() {
        val ids = LLMModel.allXAI.map { it.id }
        assertTrue("grok-4.6" in ids)
        assertEquals(ids.size, ids.toSet().size)
    }
}
