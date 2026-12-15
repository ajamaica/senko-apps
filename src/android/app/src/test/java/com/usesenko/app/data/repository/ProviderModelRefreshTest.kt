package com.usesenko.app.data.repository

import com.usesenko.app.data.model.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class ProviderModelRefreshTest {
    private fun instance(type: ProviderType = ProviderType.openAI, oauth: Boolean = false, base: String? = null) =
        ProviderInstance("p", "Provider", type, if(oauth) ProviderCredential.oauth else ProviderCredential.apiKey,
            customBaseURL = base, customUserAgent = "custom-agent")
    private val model = LLMModel("m", "Model", "Vendor")
    private inner class Harness {
        var key: String? = "old"
        var token: String? = "new"
        var live = listOf(model)
        var codex = listOf(model.copy(id = "codex"))
        var grok = listOf(model.copy(id = "grok"))
        var registry = listOf(model.copy(id = "registry"))
        var failureAt: String? = null
        var failure: Exception = IllegalStateException("failure")
        val events = mutableListOf<String>()
        val requests = mutableListOf<ProviderModelRefresh.Request>()
        val bases = mutableListOf<String>()
        val published = mutableListOf<Pair<String, List<LLMModel>>>()
        val diagnostics = mutableListOf<String>()
        fun step(name: String) { events += name; if(failureAt == name) throw failure }
        val refresh = ProviderModelRefresh("managed", { step("managed") },
            { step("key"); key }, { step("token"); token }, { id, value -> step("save:$id:$value") },
            { id, models -> step("replace"); published += id to models },
            ProviderModelRefresh.Catalogs(
                live = { step("live"); requests += it; live },
                codex = { step("codex"); codex }, grok = { step("grok"); grok },
                registry = { step("registry"); bases += it; registry }),
            info = { diagnostics += "info:$it" }, warn = { diagnostics += "warn:$it" },
            error = { message, _ -> diagnostics += "error:$message" })
        fun run(instance: ProviderInstance): Throwable? = runBlocking {
            try { refresh.refresh(instance); null } catch (error: Throwable) { error }
        }
    }

    @Test fun managedProviderInstallsWithoutReadingCredentials() {
        val h = Harness(); assertNull(h.run(instance().copy(id = "managed")))
        assertEquals(listOf("managed"), h.events); assertTrue(h.published.isEmpty())
    }

    @Test fun managedFailurePropagatesWithoutFetchingOtherCatalogs() {
        val h = Harness(); h.failureAt = "managed"
        assertSame(h.failure, h.run(instance().copy(id = "managed")))
        assertEquals(listOf("managed"), h.events)
    }

    @Test fun changedOAuthTokenIsSavedBeforeLiveFetchAndUsedInRequest() {
        val h = Harness(); assertNull(h.run(instance(ProviderType.anthropic, true)))
        assertEquals(listOf("key", "token", "save:p:new", "live", "replace"), h.events)
        assertEquals("new", h.requests.single().key); assertTrue(h.requests.single().oauth)
    }

    @Test fun unchangedOrMissingTokenDoesNotWriteCredentials() {
        for (token in listOf(null, "old")) {
            val h = Harness(); h.token = token; assertNull(h.run(instance(ProviderType.anthropic, true)))
            assertEquals(listOf("key", "token", "live", "replace"), h.events)
            assertEquals("old", h.requests.single().key)
        }
    }

    @Test fun ordinaryTokenAndSaveFailuresWarnAndUsePreviousKey() {
        for (step in listOf("token", "save:p:new")) {
            val h = Harness(); h.failureAt = step; assertNull(h.run(instance(ProviderType.anthropic, true)))
            assertEquals("old", h.requests.single().key)
            assertTrue(h.diagnostics.contains("warn:OAuth token refresh failed: failure"))
        }
    }

    @Test fun apiKeyCredentialsSkipOAuthAndEmptyKeyStillCallsLiveEndpoint() {
        val h = Harness(); h.key = ""; assertNull(h.run(instance(base = "http://localhost:11434")))
        assertEquals(listOf("key", "live", "replace"), h.events)
        assertEquals("", h.requests.single().key)
        assertEquals("http://localhost:11434/v1", h.requests.single().base)
    }

    @Test fun absentKeySkipsTokenAndLiveButStillConsultsRegistry() {
        val h = Harness(); h.key = null; assertNull(h.run(instance(ProviderType.anthropic, true)))
        assertEquals(listOf("key", "registry", "replace"), h.events)
        assertEquals(listOf("https://api.anthropic.com/v1"), h.bases)
    }

    @Test fun codexStaticCatalogRunsWithNoKeyAndAvoidsLiveAndRegistry() {
        val h = Harness(); h.key = null; assertNull(h.run(instance(oauth = true)))
        assertEquals(listOf("key", "codex", "replace"), h.events)
        assertEquals(h.codex, h.published.single().second)
    }

    @Test fun codexTokenRefreshPrecedesStaticCatalog() {
        val h = Harness(); assertNull(h.run(instance(oauth = true)))
        assertEquals(listOf("key", "token", "save:p:new", "codex", "replace"), h.events)
    }

    @Test fun emptyCodexCatalogFallsThroughToLiveWhenKeyExistsAndRegistryOtherwise() {
        for (key in listOf(null, "old")) {
            val h = Harness(); h.key = key; h.codex = emptyList(); h.token = null
            assertNull(h.run(instance(oauth = true)))
            assertEquals(if(key == null) listOf("key", "codex", "registry", "replace")
                else listOf("key", "token", "codex", "live", "replace"), h.events)
        }
    }

    @Test fun allLiveRoutesPreserveSupportedParameters() {
        for (type in ProviderType.entries.filter { it !in listOf(ProviderType.antigravity, ProviderType.unsupported, ProviderType.onDevice) }) {
            val h = Harness(); val source = instance(type, base = "https://custom.test/")
            assertNull(h.run(source))
            val request = h.requests.single()
            val keyOnly = type == ProviderType.gemini || type == ProviderType.openRouter
            assertEquals(type, request.type); assertEquals("old", request.key)
            // Gemini lists models where its chat goes: a relay the user configured, never Google's host behind it.
            assertEquals(if(type == ProviderType.openRouter) null else "https://custom.test/v1", request.base)
            assertEquals(if(keyOnly) null else "custom-agent", request.userAgent)
            assertFalse(request.oauth)
        }
    }

    @Test fun xaiAndKimiUseTheirOwnDefaultHostsWhenNoCustomBaseExists() {
        for ((type, base) in listOf(ProviderType.xAI to "https://api.x.ai/v1", ProviderType.kimiCode to "https://api.kimi.com/coding/v1")) {
            val h = Harness(); assertNull(h.run(instance(type, true)))
            assertEquals(base, h.requests.single().base)
            assertEquals("new", h.requests.single().key)
        }
    }

    @Test fun xaiEmptyLiveResultsUseBuiltInCatalogBeforeRegistry() {
        val h = Harness(); h.live = emptyList(); assertNull(h.run(instance(ProviderType.xAI)))
        assertEquals(listOf("key", "live", "grok", "replace"), h.events)
        assertEquals(h.grok, h.published.single().second)
    }

    @Test fun xaiThrownLiveErrorsSkipBuiltInCatalogAndUseRegistry() {
        val h = Harness(); h.failureAt = "live"; assertNull(h.run(instance(ProviderType.xAI)))
        assertEquals(listOf("key", "live", "registry", "replace"), h.events)
        assertEquals(h.registry, h.published.single().second)
    }

    @Test fun emptyAndFailedGrokFallbackContinueToRegistry() {
        for (failed in listOf(false, true)) {
            val h = Harness(); h.live = emptyList(); h.grok = emptyList(); if(failed) h.failureAt = "grok"
            assertNull(h.run(instance(ProviderType.xAI)))
            assertEquals(listOf("key", "live", "grok", "registry", "replace"), h.events)
        }
    }

    @Test fun unsupportedTypesSkipLiveRequestsButKeepRegistryFallback() {
        for (type in listOf(ProviderType.antigravity, ProviderType.unsupported)) {
            val h = Harness(); assertNull(h.run(instance(type)))
            assertEquals(listOf("key", "registry", "replace"), h.events)
            assertEquals(listOf("https://api.openai.com/v1"), h.bases)
        }
    }

    @Test fun emptyLiveAndRegistryResultsDoNotPublish() {
        val h = Harness(); h.live = emptyList(); h.registry = emptyList()
        assertNull(h.run(instance())); assertTrue(h.published.isEmpty())
        assertEquals(listOf("key", "live", "registry"), h.events)
    }

    @Test fun registryDefaultHostsCoverEveryProviderType() {
        val defaults = mapOf(ProviderType.anthropic to "https://api.anthropic.com/v1",
            ProviderType.gemini to "https://generativelanguage.googleapis.com", ProviderType.openRouter to "https://openrouter.ai/api/v1",
            ProviderType.xAI to "https://api.x.ai/v1", ProviderType.kimiCode to "https://api.kimi.com/coding/v1")
        for (type in ProviderType.entries.filter { it != ProviderType.onDevice }) {
            val h = Harness(); h.key = null; h.codex = emptyList()
            assertNull(h.run(instance(type)))
            assertEquals(listOf(defaults[type] ?: "https://api.openai.com/v1"), h.bases)
        }
    }

    @Test fun onDeviceModelsNeverRefreshFromTheNetwork() {
        val h = Harness(); h.key = null
        assertNull(h.run(instance(ProviderType.onDevice)))
        assertTrue(h.requests.isEmpty())
        assertTrue(h.bases.isEmpty())
    }

    @Test fun registryUsesEffectiveCustomUrlIncludingAppendSuffixSetting() {
        for (append in listOf(true, false)) {
            val h = Harness(); h.key = null
            assertNull(h.run(instance(base = "https://custom.test/").copy(appendV1Suffix = append)))
            assertEquals(listOf(if(append) "https://custom.test/v1" else "https://custom.test"), h.bases)
        }
    }

    @Test fun thirdPartyEmptyDiagnosticKeepsExistingMarkerPolicy() {
        for (base in listOf(null, "https://API.OPENAI.COM", "https://chatgpt.com", "https://openrouter.ai", "https://local.test")) {
            val h = Harness(); h.key = null; h.registry = emptyList(); assertNull(h.run(instance(base = base)))
            assertEquals(base == "https://local.test", h.diagnostics.any { it.contains("Third-party endpoint") })
        }
    }

    @Test fun keyStaticRegistryAndPublishFailuresPropagate() {
        for (step in listOf("key", "codex", "registry", "replace")) {
            val h = Harness(); h.failureAt = step
            if(step == "registry") h.key = null
            assertSame(h.failure, h.run(instance(oauth = step == "codex")))
            assertEquals(step, h.events.last())
        }
    }

    @Test fun tokenCancellationEscapesBeforeCatalogsOrCredentialWrites() {
        val h = Harness(); h.failureAt = "token"; h.failure = CancellationException("stop")
        assertSame(h.failure, h.run(instance(ProviderType.anthropic, true)))
        assertEquals(listOf("key", "token"), h.events); assertTrue(h.diagnostics.isEmpty())
    }

    @Test fun saveCancellationEscapesBeforeCatalogs() {
        val h = Harness(); h.failureAt = "save:p:new"; h.failure = CancellationException("stop")
        assertSame(h.failure, h.run(instance(ProviderType.anthropic, true)))
        assertEquals(listOf("key", "token", "save:p:new"), h.events)
        assertFalse(h.diagnostics.any { it.startsWith("warn:") })
    }

    @Test fun liveCancellationEscapesWithoutRegistryFallback() {
        val h = Harness(); h.failureAt = "live"; h.failure = CancellationException("stop")
        assertSame(h.failure, h.run(instance()))
        assertEquals(listOf("key", "live"), h.events)
        assertFalse(h.diagnostics.any { it.startsWith("error:") })
    }

    @Test fun grokCancellationEscapesWithoutRegistryFallback() {
        val h = Harness(); h.live = emptyList(); h.failureAt = "grok"; h.failure = CancellationException("stop")
        assertSame(h.failure, h.run(instance(ProviderType.xAI)))
        assertEquals(listOf("key", "live", "grok"), h.events)
    }

    @Test fun cancellationAtUncaughtBoundariesStillPropagates() {
        for (step in listOf("managed", "key", "codex", "registry", "replace")) {
            val h = Harness(); h.failureAt = step; h.failure = CancellationException("stop")
            if(step == "registry") h.key = null
            val source = instance(oauth = step == "codex").let { if(step == "managed") it.copy(id = "managed") else it }
            assertSame(h.failure, h.run(source)); assertEquals(step, h.events.last())
        }
    }

    @Test fun geminiListsModelsAtTheConfiguredBase() {
        val request = { base: String? -> ProviderModelRefresh.Request(ProviderType.gemini, "k", base, false, null) }
        assertEquals("https://generativelanguage.googleapis.com/v1beta/models", ProviderModelRefresh.geminiModelsEndpoint(request(null)))
        assertEquals("https://relay.stub.invalid/v1beta/models", ProviderModelRefresh.geminiModelsEndpoint(request("https://relay.stub.invalid/v1beta")))
        assertEquals("https://relay.stub.invalid/g/models?tenant=t", ProviderModelRefresh.geminiModelsEndpoint(request("https://relay.stub.invalid/g?tenant=t")))
    }
}
