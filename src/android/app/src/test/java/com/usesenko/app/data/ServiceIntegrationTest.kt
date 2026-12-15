package com.usesenko.app.data

import org.junit.Assert.*
import org.junit.Test
import java.io.File

class ServiceIntegrationTest {
    private val integration get() = ServiceIntegration.parseCatalog(File("../../shared/integrations/catalog.json").readText()).first { it.id == "github" }

    @Test fun recognizesExistingAliasesWithCliPrecedence() {
        assertEquals("GH_TOKEN", integration.effectiveKey(mapOf("GH_TOKEN" to "first", "GITHUB_TOKEN" to "second")))
        assertEquals("GITHUB_TOKEN", integration.effectiveKey(mapOf("GH_TOKEN" to "  ", "GITHUB_TOKEN" to "second")))
        assertNull(integration.effectiveKey(mapOf("OTHER_TOKEN" to "unrelated")))
    }

    @Test fun rejectsHeaderInjectionAndMalformedTokens() {
        assertEquals("github_pat_test", ServiceIntegration.cleanToken(" github_pat_test\n"))
        for (value in listOf("", "a b", "a\r\nX-Header: value", "a\tb", "非ascii", "a".repeat(1025))) {
            assertThrows(IllegalArgumentException::class.java) { ServiceIntegration.cleanToken(value) }
        }
    }

    @Test fun restrictedRequestsDoNotClaimTokenIsInvalid() {
        IntegrationConnectionClient.checkStatus(200)
        val invalid = assertThrows(IllegalStateException::class.java) { IntegrationConnectionClient.checkStatus(401) }
        assertTrue(invalid.message!!.contains("didn’t accept"))
        for (code in listOf(403, 429)) {
            val restricted = assertThrows(IllegalStateException::class.java) { IntegrationConnectionClient.checkStatus(code) }
            assertTrue(restricted.message!!.contains("restricted"))
        }
        assertThrows(IllegalStateException::class.java) { IntegrationConnectionClient.checkStatus(302) }
    }

    @Test fun catalogSkillIsBundledAndContainsNoEmbeddedCredential() {
        val skill = File("../../shared/integrations/${integration.skillPath}").readText()
        assertTrue(skill.contains("name: ${integration.skillID}"))
        assertTrue(skill.contains("GH_TOKEN"))
        assertTrue(skill.contains("GITHUB_TOKEN"))
        assertTrue(integration.tokenURL.startsWith("https://github.com/"))
    }
    private val catalog get() = ServiceIntegration.parseCatalog(File("../../shared/integrations/catalog.json").readText())

    @Test fun serviceRequestsNeverShareAnEndpointOrVersion() {
        val notion = catalog.first { it.id == "notion" }
        val home = catalog.first { it.id == "home_assistant" }
        val request = IntegrationConnectionClient.request(notion, "test_token")
        assertEquals("https://api.notion.com/v1/users/me", request.url.toString())
        assertEquals("2026-03-11", request.header("Notion-Version"))
        assertNull(request.header("X-GitHub-Api-Version"))
        val local = IntegrationConnectionClient.request(home, "test_token", "http://homeassistant.local:8123/", true)
        assertEquals("http://homeassistant.local:8123/api/", local.url.toString())
        assertEquals("Bearer test_token", local.header("Authorization"))
        assertNull(local.header("Notion-Version"))
        assertEquals(listOf("HOME_ASSISTANT_TOKEN", "HOME_ASSISTANT_URL"), home.environmentKeys)
        assertEquals("NOTION_API_KEY", notion.effectiveKey(mapOf("NOTION_API_KEY" to "legacy")))
    }

    @Test fun homeServerRejectsUnsafeOrAmbiguousAddresses() {
        for (url in listOf("", "homeassistant.local:8123", "file:///tmp/test", "https://user:pass@home.local", "https://home.local/api", "https://home.local/?token=test", "https://home.local/#secret", "https://home.local:70000", "http://home.local:8123")) {
            assertThrows(IllegalArgumentException::class.java) { IntegrationConnectionClient.serverURL(url, false) }
        }
        assertEquals("https://home.example.com", IntegrationConnectionClient.serverURL(" https://home.example.com/ ", false))
        assertEquals("http://192.168.1.20:8123", IntegrationConnectionClient.serverURL("http://192.168.1.20:8123", true))
        assertEquals("http://[::1]:8123", IntegrationConnectionClient.serverURL("http://[::1]:8123/", true))
    }

    @Test fun successfulHttpMustStillMatchTheServiceResponse() {
        val notion = catalog.first { it.id == "notion" }
        val home = catalog.first { it.id == "home_assistant" }
        assertEquals("Workspace bot", IntegrationConnectionClient.account("""{"object":"user","id":"bot","name":"Workspace bot"}""", 200, notion))
        assertEquals("Home Assistant", IntegrationConnectionClient.account("""{"message":"API running."}""", 200, home))
        for (service in catalog) {
            assertThrows(IllegalStateException::class.java) { IntegrationConnectionClient.account("<html>sign in</html>", 200, service) }
            assertThrows(IllegalStateException::class.java) { IntegrationConnectionClient.account("{}", 200, service) }
            assertTrue(File("../../shared/integrations/${service.skillPath}").readText().contains("name: ${service.skillID}"))
        }
        assertThrows(IllegalStateException::class.java) { IntegrationConnectionClient.account("""{"login":"wrong-service"}""", 200, notion) }
    }

    @Test fun personalTokenServicesUseTheirDocumentedAuthentication() {
        val endpoints = mapOf("todoist" to "https://api.todoist.com/api/v1/user", "linear" to "https://api.linear.app/graphql",
            "airtable" to "https://api.airtable.com/v0/meta/whoami", "gitlab" to "https://gitlab.com/api/v4/user")
        for ((id, url) in endpoints) {
            val request = IntegrationConnectionClient.request(catalog.first { it.id == id }, "test_secret")
            assertEquals(url, request.url.toString())
            assertTrue(request.url.query.isNullOrEmpty())
            assertEquals(if (id == "linear") "POST" else "GET", request.method)
            if (id == "gitlab") {
                assertEquals("test_secret", request.header("PRIVATE-TOKEN"))
                assertNull(request.header("Authorization"))
            } else assertEquals(if (id == "linear") "test_secret" else "Bearer test_secret", request.header("Authorization"))
            if (id == "linear") {
                val buffer = okio.Buffer()
                request.body!!.writeTo(buffer)
                val query = org.json.JSONObject(buffer.readUtf8()).getString("query")
                assertTrue(query.contains("viewer { id name }"))
                assertFalse(query.contains("test_secret"))
            }
        }
    }

    @Test fun personalTokenIdentityAndGraphqlErrorsAreValidated() {
        val cases = mapOf(
            "todoist" to ("""{"id":"123","full_name":"Test User","token":"must-not-display"}""" to "Test User"),
            "linear" to ("""{"data":{"viewer":{"id":"123","name":"Test User"}}}""" to "Test User"),
            "airtable" to ("""{"id":"usr123"}""" to "usr123"),
            "gitlab" to ("""{"id":123,"username":"tester"}""" to "@tester"))
        cases.forEach { (id, sample) ->
            assertEquals(sample.second, IntegrationConnectionClient.account(sample.first, 200, catalog.first { it.id == id }))
        }
        val linear = catalog.first { it.id == "linear" }
        val partial = """{"data":{"viewer":{"id":"123","name":"Test User"}},"errors":[{"message":"must-not-display"}]}"""
        val error = assertThrows(IllegalStateException::class.java) { IntegrationConnectionClient.account(partial, 200, linear) }
        assertFalse(error.message!!.contains("must-not-display"))
        assertFalse(catalog.any { it.id in listOf("slack", "google", "spotify", "dropbox", "trello") })
    }

}
