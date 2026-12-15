package com.usesenko.app.ui.settings

import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import org.junit.Assert.assertEquals
import org.junit.Test

/** The endpoint row of a shadow voice service. */
class VoiceEndpointLabelTest {
    private fun instance(baseUrl: String?) = ProviderInstance(
        id = "a",
        label = "Mine",
        providerType = ProviderType.openAI,
        credentialType = ProviderCredential.apiKey,
        customBaseURL = baseUrl,
    )

    @Test fun customBaseUrlWins() {
        assertEquals("https://relay.example/v1", voiceEndpointLabel(instance("https://relay.example/v1")))
    }

    @Test fun noBaseUrlShowsTheProviderName() {
        assertEquals("OpenAI", voiceEndpointLabel(instance(null)))
    }

    @Test fun blankBaseUrlCountsAsUnset() {
        assertEquals("OpenAI", voiceEndpointLabel(instance("")))
        assertEquals("OpenAI", voiceEndpointLabel(instance("   ")))
    }
}
