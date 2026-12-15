package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMError
import org.junit.Assert.*
import org.junit.Test

class OpenAIEndpointsTest {
    private val base = "https://relay.test:8443/compatible/v1"
    private fun routes(azure: Boolean = false, azureBase: String? = null) = OpenAIEndpoints(base, azure, azureBase)

    @Test fun `root override retains authority and replaces path query and fragment`() {
        val routes = OpenAIEndpoints("$base?old=yes#fragment", false, null)
        assertEquals("https://relay.test:8443/custom?q=a%2Fb?c", routes.hostRoot("/custom?q=a%2Fb?c"))
        assertEquals("https://relay.test:8443/custom", routes.hostRoot("/custom"))
        assertEquals("https://relay.test:8443/custom?", routes.hostRoot("/custom?"))
    }

    @Test fun `double slash override remains a path on the configured host`() {
        assertEquals("https://relay.test:8443//other.test/path", routes().hostRoot("//other.test/path"))
    }

    @Test(expected = IllegalArgumentException::class)
    fun `public root helper rejects relative paths`() {
        routes().hostRoot("relative/path")
    }

    @Test fun `ordinary modeled endpoints preserve exact base concatenation`() {
        val routes = routes()
        assertEquals("$base/responses", routes.modeled("/responses", "model", null))
        assertEquals("${base}custom", routes.modeled("custom", "model", "ignored-relative"))
        assertEquals("https://relay.test:8443/prefix/chat?x=1", routes.modeled("/responses", "model", "/prefix/chat?x=1"))
    }

    @Test fun `Azure suffix cleanup and query preservation apply to all modeled paths`() {
        for (suffix in listOf("", "/", "/v1", "/openai/", "/openai/v1///")) {
            val routes = routes(true, "  https://azure.test/resource$suffix?api-version=preview&extra=a%2Fb  ")
            for (path in listOf("/chat/completions", "/responses", "/images/generations", "/images/edits")) {
                assertEquals("https://azure.test/resource/openai/deployments/my-deployment$path?api-version=preview&extra=a%2Fb",
                    routes.modeled(path, "my-deployment", null))
            }
        }
    }

    @Test fun `model and override are per-call route inputs`() {
        val routes = routes(true, "https://azure.test")
        assertEquals("https://azure.test/openai/deployments/first/responses", routes.modeled("/responses", "first", null))
        assertEquals("https://azure.test/openai/deployments/second/responses", routes.modeled("/responses", "second", null))
        assertEquals("https://relay.test:8443/custom", routes.modeled("/responses", "second", "/custom"))
    }

    @Test fun `Azure fallback does not modify regular endpoints`() {
        for (azureBase in listOf(null, "", "  ")) {
            assertEquals("$base/responses", routes(true, azureBase).modeled("/responses", "model", null))
        }
        assertEquals("$base/responses", routes(false, "https://azure.test").modeled("/responses", "model", null))
    }

    @Test fun `invalid override base falls back before Azure routing`() {
        val routes = OpenAIEndpoints("invalid-base", true, "https://azure.test")
        assertNull(routes.hostRoot("/custom"))
        assertEquals("invalid-base/responses", routes.modeled("/responses", "model", "/custom"))
        assertEquals("https://azure.test/openai/deployments/model/responses", routes.modeled("/responses", "model", null))
    }

    @Test fun `raw routing bypasses Azure and distinguishes relative absolute and default endpoints`() {
        val routes = routes(true, "https://azure.test")
        assertEquals("$base/chat/completions", routes.passthrough(null, null))
        assertEquals("$base/jobs?q=1", routes.passthrough("jobs?q=1", "/ignored"))
        assertEquals("$base/", routes.passthrough("", null))
        assertEquals("https://relay.test:8443/jobs?q=1", routes.passthrough("/jobs?q=1", "/ignored"))
        assertEquals("https://relay.test:8443/default", routes.passthrough(null, "/default"))
    }

    @Test fun `raw absolute endpoint reports invalid base while default retains historical fallback`() {
        val routes = OpenAIEndpoints("invalid-base", true, "https://azure.test")
        val error = assertThrows(LLMError.ProviderError::class.java) { routes.passthrough("/jobs", null) }
        assertTrue(error.message.orEmpty().contains("Invalid passthrough endpoint: /jobs"))
        assertEquals("invalid-base/chat/completions", routes.passthrough(null, "/default"))
    }
}
