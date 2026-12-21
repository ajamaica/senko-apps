package com.usesenko.app.managed

import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.provider.openai.OpenAIProvider
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SenkoManagedTest {
    @Test fun connectionCapacity() {
        fun full(json: String) = Json.decodeFromString<SenkoApiClient.ChatDirectory>(json).atLimit
        assertTrue(full("""{"services":[],"used":1,"limit":1}"""))
        assertFalse(full("""{"services":[],"used":4,"limit":5}"""))
        assertTrue(full("""{"services":[],"used":6,"limit":5}"""))
        assertFalse(full("""{"services":[],"used":8,"limit":null}"""))
        assertFalse(full("""{"services":[]}"""))
    }

    @Test fun chatIntegrationIdsAndSearch() {
        assertTrue(validIntegrationId("one_drive"))
        assertFalse(validIntegrationId("../mail"))
        assertFalse(validIntegrationId("mail/connect"))
        val drive = SenkoApiClient.ChatConnection("googledrive", "available", "Google Drive",
            "Files", "Files", "gdrive", false)
        val mail = SenkoApiClient.ChatConnection("gmail", "available", "Gmail", "Inbox", "Communication", "email")
        val box = SenkoApiClient.ChatConnection("box", "available", "Box", "Drive files", "Files", featured = false)
        val apps = listOf(mail, box, drive)
        fun matches(search: String, filter: String = "popular") =
            SenkoApiClient.ChatConnection.matching(apps, search, filter).map { it.id }
        assertEquals(listOf("gmail"), matches(""))
        assertEquals(listOf("box", "googledrive"), matches("", "Files"))
        assertEquals(listOf("googledrive"), matches(" G-Drive ", "linked"))
        assertEquals(listOf("googledrive", "box"), matches("DRIVE"))
        assertEquals(listOf("box", "gmail"), matches("box"))
        assertEquals(listOf("gmail"), matches("email"))
        assertTrue(matches("nonexistent").isEmpty())
    }

    @Test fun chatSignInLinksOnlyOpenComposio() {
        assertTrue(validChatConnectLink("https://connect.composio.dev/link/test"))
        for (invalid in listOf("http://connect.composio.dev/link/test", "https://connect.composio.dev/",
            "https://connect.composio.dev.example.org/link", "https://connect.composio.dev@example.org/link")) {
            assertFalse(validChatConnectLink(invalid))
        }
    }

    @org.junit.Test
    fun mediaErrorsPreserveActionableDetail() {
        val error = SenkoApiException(400, "invalid_reference_image", "[invalid_reference_image] Attach a PNG or JPEG.")
        org.junit.Assert.assertEquals(400, error.status)
        org.junit.Assert.assertEquals("invalid_reference_image", error.code)
        org.junit.Assert.assertTrue(error.message!!.contains("Attach a PNG or JPEG."))
        org.junit.Assert.assertTrue(SenkoApiException(401, "sign_in_required").message!!.contains("Device access"))
    }

    // JVM tests resolve resource IDs without loading Android's stub Context.
    private fun planString(id: Int): String = when (id) {
        com.usesenko.app.R.string.plan_no_active_subscription -> "No active subscription"
        com.usesenko.app.R.string.plan_subscription -> "Subscription"
        com.usesenko.app.R.string.plan_access -> "Senko access"
        else -> error("Unexpected plan title resource: $id")
    }

    @Test fun `plan fallback labels use the supplied resource resolver`() {
        val account = SenkoBillingAccount(subscriptionActive = true, subscriptionRequired = true)
        assertEquals("localized subscription", account.planTitle { id ->
            assertEquals(com.usesenko.app.R.string.plan_subscription, id)
            "localized subscription"
        })
        assertEquals("localized access", account.copy(subscriptionActive = false, subscriptionRequired = false).planTitle { id ->
            assertEquals(com.usesenko.app.R.string.plan_access, id)
            "localized access"
        })
    }

    @Test fun `managed edits keep top level and envelope references and reject malformed images`() {
        val parse: (String) -> List<String> = { com.usesenko.app.sandbox.offload.managedImageReferences(it) }
        assertEquals(listOf("/var/senko/attachments/photo.png"), parse("""{"prompt":"Edit","image":"/var/senko/attachments/photo.png"}"""))
        assertEquals(listOf("first", "second"), parse("""{"images":["first","second"]}"""))
        assertEquals(listOf("reference"), parse("""{"extra_body":{"image":"reference"}}"""))
        assertTrue(parse("A new image").isEmpty())
        assertTrue(runCatching { parse("""{"images":[]}""") }.isFailure)
        assertTrue(runCatching { parse("""{"image":42}""") }.isFailure)
    }

    @Test fun `bundled pricing has three complete bundles and token packs`() {
        val catalog = SenkoPricingCatalog.preview
        assertEquals(3, catalog.plans.size)
        assertTrue(catalog.plans.all { it.tokens > 0 && (it.images ?: 0) > 0 && (it.speechCharacters ?: 0) > 0 })
        assertEquals(1699, catalog.plans.first { it.id == "plus" }.priceCents)
        assertEquals(3, catalog.tokenPacks.size)
    }

    @Test fun `billing plan requires server confirmed active subscription`() {
        val inactive = Json.decodeFromString<SenkoBillingAccount>("""{"subscription_active":false,"subscription_required":true,"plan_id":"plus"}""")
        assertEquals("No active subscription", inactive.planTitle(::planString))
        val active = Json.decodeFromString<SenkoBillingAccount>("""{"subscription_active":true,"subscription_required":true,"plan_id":"plus"}""")
        assertEquals("Plus", active.planTitle(::planString))
        assertTrue(runCatching { Json.decodeFromString<SenkoBillingAccount>("""{"plan_id":"plus"}""") }.isFailure)
    }

    @Test fun `development access does not pretend to be a purchase`() {
        val account = Json.decodeFromString<SenkoBillingAccount>("""{"subscription_active":false,"subscription_required":true,"plan_id":"max","entitlement_source":"development","access_active":true}""")
        assertEquals("Max", account.planTitle(::planString))
        assertFalse(account.subscriptionActive)
        assertEquals("No active subscription", account.copy(accessActive = false).planTitle(::planString))
    }

    @Test fun `only personal allowance errors offer subscriptions`() {
        for (code in listOf("quota_exceeded", "media_quota_exceeded", "subscription_required")) {
            assertTrue(SenkoAllowanceNotice.shouldPresent(if (code == "subscription_required") 402 else 429, code))
            assertFalse(SenkoAllowanceNotice.shouldPresent(503, code))
        }
        for (code in listOf("too_many_requests", "service_quota_exceeded", "upstream_error", "")) {
            assertFalse(SenkoAllowanceNotice.shouldPresent(429, code))
        }
    }

    @Test fun `disabled auth config needs no identity fields`() {
        val config = Json.decodeFromString<SenkoAuthConfig>("""{"enabled":false}""")
        assertFalse(config.isUsable())
    }
    @Test fun `managed sign in requires complete secure identity configuration`() {
        val config = SenkoAuthConfig(true, "oidc", "https://identity.example", "https://identity.example/authorize",
            "https://identity.example/token", mapOf("android" to "public-client"), listOf("openid"))
        assertTrue(config.isUsable())
        assertFalse(config.copy(tokenEndpoint = "http://identity.example/token").isUsable())
        assertFalse(config.copy(clientIds = mapOf("ios" to "client")).isUsable())
        assertFalse(config.copy(scopes = emptyList()).isUsable())
        assertFalse(config.copy(enabled = false).isUsable())
    }
    @Test fun `guest configuration is usable without identity vendor`() {
        val config = Json.decodeFromString<SenkoAuthConfig>("""{"enabled":true,"mode":"guest"}""")
        assertTrue(config.isUsable())
        assertFalse(config.copy(enabled = false).isUsable())
        assertFalse(config.copy(mode = "unsupported").isUsable())
        val tokens = Json.decodeFromString<SenkoTokens>("""{"access_token":"opaque-test","token_type":"bearer","expires_in":2592000}""")
        assertNull(tokens.refreshToken)
        assertEquals(2592000L, tokens.expiresIn)
    }
    @Test fun `managed account errors are actionable without reflecting server secrets`() {
        assertTrue(SenkoApiException(403, "account_pending").message!!.contains("waiting for access"))
        assertFalse(SenkoApiException(500, "sensitive-server-detail").message!!.contains("sensitive"))
    }
    @Test fun `rate limits distinguish account capacity and concurrency`() {
        assertTrue(SenkoApiException(429, "quota_exceeded").message!!.contains("remaining Senko allowance"))
        assertTrue(SenkoApiException(429, "service_quota_exceeded").message!!.contains("shared daily capacity"))
        assertTrue(SenkoApiException(429, "too_many_requests").message!!.contains("other requests"))
        assertFalse(SenkoApiException(429, "private-detail").message!!.contains("private-detail"))
    }
    @Test fun `managed bearer uses chat completions streaming and refreshes for every request`() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            repeat(2) { server.enqueue(MockResponse().setHeader("Content-Type", "text/event-stream")
                .setBody("data: {\"choices\":[{\"delta\":{\"content\":\"Hello\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n")) }
            var generation = 0
            val provider = OpenAIProvider.oauthOpenAICompat(
                oauthTokenProvider = { "session-${++generation}" },
                model = LLMModel("senko-default", "Senko", "openAI"),
                basePath = server.url("/v1").toString(), managedAccount = true,
            )
            repeat(2) { index ->
                val response = provider.sendMessage(listOf(LLMMessage(LLMMessage.Role.USER, "Hello")), null, 256)
                assertEquals("Hello", response.text)
                val request = server.takeRequest()
                assertEquals("/v1/chat/completions", request.path)
                assertEquals("Bearer session-${index + 1}", request.getHeader("Authorization"))
                assertNull(request.getHeader("Chatgpt-Account-Id"))
                assertNull(request.getHeader("Openai-Beta"))
                assertTrue(JSONObject(request.body.readUtf8()).getBoolean("stream"))
            }
        } finally { server.shutdown() }
    }
    @Test fun `managed requests clamp caller output budget to bootstrap model limit`() {
        val provider = OpenAIProvider.oauthOpenAICompat({ "session" },
            LLMModel("senko-default", "Senko", "openAI", maxOutputTokens = 4096),
            "https://senko.example/v1", managedAccount = true)
        val body = provider.buildRequestBody(listOf(LLMMessage(LLMMessage.Role.USER, "Hello")),
            null, 8192, true, null, emptyList())
        assertEquals(4096, body.getInt("max_completion_tokens"))
        assertFalse(body.has("reasoning_effort"))
    }
    @Test fun `managed requests do not follow redirects`() = runBlocking {
        val server = MockWebServer()
        server.start()
        try {
            server.enqueue(MockResponse().setResponseCode(307).setHeader("Location", server.url("/stolen")))
            val provider = OpenAIProvider.oauthOpenAICompat({ "private-session" },
                LLMModel("senko-default", "Senko", "openAI"), server.url("/v1").toString(), managedAccount = true)
            runCatching { provider.sendMessage(listOf(LLMMessage(LLMMessage.Role.USER, "Hello")), null, 256) }
            assertEquals(1, server.requestCount)
        } finally { server.shutdown() }
    }
}
