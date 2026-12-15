package com.usesenko.app.managed

import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test

class SenkoMediaPolicyTest {
    private fun config() = ProviderConfig(
        instances = mutableListOf(
            ProviderInstance("senko-managed", "Senko", ProviderType.openAI, ProviderCredential.apiKey),
            ProviderInstance("custom", "Custom", ProviderType.openAI, ProviderCredential.apiKey),
        ),
        modelEntries = mutableListOf(
            ModelEntry("senko-managed", LLMModel("senko-default", "Senko", "openai"), uuid = "managed-chat"),
            ModelEntry("custom", LLMModel("custom-model", "Custom", "openai"), uuid = "custom-chat"),
        ),
        modelGroups = mutableListOf(ModelGroup(id = "default", name = "Senko", memberEntryIds = mutableListOf("managed-chat"))),
        defaultPrimaryGroupId = "default",
    )

    @Test fun `custom conversations never inherit managed default`() {
        val config = config()
        assertTrue(SenkoMediaPolicy.usesSenko(config, null, null, true))
        assertFalse(SenkoMediaPolicy.usesSenko(config, """{"type":"entry","entryId":"custom-chat"}""", null, true))
        assertFalse(SenkoMediaPolicy.usesSenko(config, null, "custom-model", false))
        assertFalse(SenkoMediaPolicy.usesSenko(config, null, null, false))
    }

    @Test fun `resolved member controls mixed group and switching`() {
        val config = config()
        assertTrue(SenkoMediaPolicy.usesSenko(config, """{"type":"group","groupId":"mixed","lastEntryId":"managed-chat"}""", null, false))
        assertFalse(SenkoMediaPolicy.usesSenko(config, """{"type":"group","groupId":"mixed","lastEntryId":"custom-chat"}""", null, false))
        assertFalse(SenkoMediaPolicy.usesSenko(config, """{"type":"group","groupId":"default"}""", null, false))
        config.instances.first().isEnabled = false
        assertFalse(SenkoMediaPolicy.usesSenko(config, """{"type":"entry","entryId":"managed-chat"}""", null, false))
    }

    @Test fun `group binding without cached entry resolves only its saved model`() {
        val config = config()
        val binding = """{"type":"group","groupId":"default"}"""
        assertTrue(SenkoMediaPolicy.usesSenko(config, binding, "senko-default", false))
        assertFalse(SenkoMediaPolicy.usesSenko(config, binding, "custom-model", false))
        assertFalse(SenkoMediaPolicy.usesSenko(config, binding, null, false))
        config.instances.first().isEnabled = false
        assertFalse(SenkoMediaPolicy.usesSenko(config, binding, "senko-default", false))
    }

    @Test fun `ambiguous legacy model cannot grant managed access`() {
        val config = config()
        assertTrue(SenkoMediaPolicy.usesSenko(config, null, "senko-default", false))
        config.modelEntries.add(ModelEntry("custom", LLMModel("senko-default", "Other", "openai")))
        assertFalse(SenkoMediaPolicy.usesSenko(config, null, "senko-default", false))
    }
}
