package com.usesenko.app.data

import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelGroup
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.ProviderEntrySelection
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Which members of a model group a chat may route to: hidden entries, disabled providers and providers
 * without a credential are passed over, and the group keeps going with the rest, in group order.
 * A fallback group then uses the first member of this list (the choice itself lives in the chat view model).
 */
class GroupResolveCredentialFilterTest {
    private class Member(
        val id: String, val hidden: Boolean = false, val enabled: Boolean = true, val credentialed: Boolean = true, val ownerExists: Boolean = true,
    )

    private fun usable(id: String) = Member(id)
    private fun noKey(id: String) = Member(id, credentialed = false)
    private fun disabled(id: String) = Member(id, enabled = false)
    private fun hidden(id: String) = Member(id, hidden = true)
    private fun ownerless(id: String) = Member(id, ownerExists = false)

    /** Each member gets a provider of its own, so its flags do not affect the others. */
    private fun available(vararg members: Member): List<String> {
        val config = ProviderConfig(
            instances = members.filter { it.ownerExists }.map {
                ProviderInstance(id = "p-${it.id}", label = it.id, providerType = ProviderType.openAI, credentialType = ProviderCredential.apiKey, isEnabled = it.enabled, createdAt = 0)
            }.toMutableList(),
            modelEntries = members.map {
                ModelEntry(providerInstanceId = "p-${it.id}", baseModel = LLMModel(it.id, it.id, "test"), isHidden = it.hidden, uuid = it.id)
            }.toMutableList(),
        )
        val credentialed = members.filter { it.credentialed }.map { "p-${it.id}" }.toSet()
        val group = ModelGroup(id = "group", name = "Group", memberEntryIds = members.map { it.id }.toMutableList())
        return ProviderEntrySelection(config).availableMembers(group) { it.id in credentialed }.map { it.id }
    }

    @Test fun leadingMembersWithoutAKeyAreSkippedNotTheWholeGroup() {
        val members = available(
            noKey("anthropic/claude-sonnet-5"), noKey("anthropic/claude-sonnet-4-6"), noKey("anthropic/claude-opus-5"),
            usable("openai/gpt-5.6-terra"), usable("openai/gpt-5.6-sol"),
        )
        assertEquals("openai/gpt-5.6-terra", members.first())
    }

    @Test fun aGroupWithNoUsableMemberResolvesToNothing() {
        assertTrue(available(noKey("a/1"), disabled("b/2"), hidden("c/3")).isEmpty())
    }

    @Test fun hiddenAndDisabledLeadersArePassedOver() {
        assertEquals("b/2", available(hidden("a/1"), usable("b/2")).first())
        assertEquals("b/2", available(disabled("a/1"), usable("b/2")).first())
    }

    @Test fun aMemberWhoseProviderIsGoneIsPassedOver() {
        assertEquals(listOf("b/2"), available(ownerless("a/1"), usable("b/2")))
    }

    @Test fun theRestKeepTheirGroupOrder() {
        assertEquals(listOf("b/2", "c/3"), available(noKey("a/1"), usable("b/2"), usable("c/3")))
    }

    @Test fun whenAllAreUsableTheFirstLeads() {
        assertEquals("a/1", available(usable("a/1"), usable("b/2")).first())
    }
}
