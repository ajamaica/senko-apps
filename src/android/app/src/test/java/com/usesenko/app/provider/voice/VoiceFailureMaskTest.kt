package com.usesenko.app.provider.voice

import com.usesenko.app.util.SecretRedaction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The error a speech request throws carries the server's answer masked and cut: read-aloud and the voice
 * screens log it and show it. Made-up values only.
 */
class VoiceFailureMaskTest {
    private val secret = "made-up-secret-9902"
    private val mask = SecretRedaction.MASK

    private fun messageFor(body: String, code: Int = 400) = VoiceProviderException.Http(code, body.toByteArray()).message.orEmpty()

    @Test fun theServersMessageIsMaskedAndCut() {
        val message = messageFor("""{"error":{"message":"refused api_key=$secret and Bearer $secret ${"x".repeat(3000)}"}}""")
        assertFalse(message, message.contains(secret))
        assertTrue(message, message.startsWith("Request failed (HTTP 400): refused api_key=$mask and Bearer $mask"))
        assertTrue("cut: ${message.length}", message.length <= 600)
    }

    @Test fun anAnswerWithoutTheVendorsErrorShapeIsNotShown() {
        for (body in listOf("X-Api-Key: $secret", """{"trace":"x","api_key":"$secret"}""", "token=$secret")) {
            assertEquals("Request failed (HTTP 400)", messageFor(body))
        }
        assertEquals("Request failed (HTTP 400): no", messageFor("""{"detail":"no","api_key":"$secret"}"""))
    }

    @Test fun aPlainAnswerIsNotShownAndNoAnswerReadsAsBefore() {
        assertEquals("Request failed (HTTP 500)", messageFor("upstream timed out", 500))
        assertEquals("Request failed (HTTP 404) — check the provider's Base URL and model name",
            VoiceProviderException.Http(404, null).message)
    }
}
