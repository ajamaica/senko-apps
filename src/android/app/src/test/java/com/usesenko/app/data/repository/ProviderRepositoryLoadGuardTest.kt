package com.usesenko.app.data.repository

import android.content.ContextWrapper
import android.content.SharedPreferences
import com.usesenko.app.data.model.*
import org.junit.Assert.*
import org.junit.Test
import java.lang.reflect.Proxy

class ProviderRepositoryLoadGuardTest {
    internal class Fixture(failLoad: Boolean = true) {
        val storage = ProviderConfigStorageFixture().also { h ->
            h.seed(); if(failLoad) { h.memory = "invalid"; h.failureAt = "count" }
        }
        val values = mutableMapOf<String, Any?>("apikey_p" to "secret")
        val effects = mutableListOf<String>()
        val prefs: SharedPreferences = Proxy.newProxyInstance(SharedPreferences::class.java.classLoader,
            arrayOf(SharedPreferences::class.java)) { _, method, args ->
            val key = args?.getOrNull(0) as? String
            when(method.name) {
                "getString" -> if(key == "config") storage.memory else values[key] ?: args?.getOrNull(1)
                "getBoolean", "getLong", "getInt", "getFloat", "getStringSet" -> values[key] ?: args?.getOrNull(1)
                "contains" -> values.containsKey(key)
                "getAll" -> values.toMap()
                "edit" -> editor()
                else -> null
            }
        } as SharedPreferences
        private fun editor(): SharedPreferences.Editor {
            val updates = mutableMapOf<String, Any?>()
            return Proxy.newProxyInstance(SharedPreferences.Editor::class.java.classLoader,
                arrayOf(SharedPreferences.Editor::class.java)) { proxy, method, args ->
                when {
                    method.name.startsWith("put") -> { updates[args!![0] as String] = args[1]; proxy }
                    method.name == "remove" -> { updates[args!![0] as String] = null; proxy }
                    method.name == "clear" -> { effects += "clear"; values.clear(); proxy }
                    method.name == "apply" || method.name == "commit" -> {
                        effects += method.name
                        for ((key, value) in updates) {
                            if(key == "config") { storage.memory = value as String?; storage.disk = storage.memory }
                            else if(value == null) values.remove(key) else values[key] = value
                        }
                        if(method.name == "commit") true else null
                    }
                    else -> null
                }
            } as SharedPreferences.Editor
        }
        val context = object : ContextWrapper(null) {
            override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = prefs
        }
        // These tests exercise repository ordering, with a controlled credential boundary.
        // They must not depend on the production factory failing into plaintext storage.
        val repository = ProviderRepository(context, prefs, storage.dao, false) { prefs }
    }
    private val entry = ModelEntry("p", LLMModel("model", "Model", "Vendor"), uuid = "p/model")
    private val group = ModelGroup(id = "g", name = "Group", memberEntryIds = mutableListOf("p/model"))
    private val instance = ProviderInstance("new", "New", ProviderType.openAI, ProviderCredential.apiKey)

    @Test fun failedLoadStopsEveryConfigurationMutationBeforePersistenceOrDependentEffects() {
        val actions: List<Pair<String, (ProviderRepository) -> Unit>> = listOf(
            "addInstance" to { it.addInstance(instance) }, "updateInstance" to { it.updateInstance(instance) },
            "removeInstance" to { it.removeInstance("p") }, "voiceTemplates" to { it.ensureVoiceTemplateModels() },
            "imageEndpoint" to { it.setImageEndpointResolved("p", ImageEndpointMode.auto) },
            "replaceEntries" to { it.replaceEntries("p", listOf(entry.baseModel)) },
            "addEntry" to { it.addEntry(entry) }, "updateEntry" to { it.updateEntry(entry) }, "removeEntry" to { it.removeEntry(entry.id) },
            "addGroup" to { it.addGroup(group) }, "updateGroup" to { it.updateGroup(group) }, "removeGroup" to { it.removeGroup("g") },
            "setEntryPins" to { it.setAgentLoopEntryIds(listOf(entry.id)) }, "setGroupPins" to { it.setAgentLoopGroupIds(listOf("g")) },
            "addEntryPin" to { it.addAgentLoopEntry(entry.id) }, "removeEntryPin" to { it.removeAgentLoopEntry(entry.id) },
            "addGroupPin" to { it.addAgentLoopGroup("g") }, "removeGroupPin" to { it.removeAgentLoopGroup("g") },
            "reorderEntryPins" to { it.reorderAgentLoopEntries(emptyList()) }, "reorderGroupPins" to { it.reorderAgentLoopGroups(emptyList()) },
            "reorderInstances" to { it.reorderInstances(listOf("p")) }, "reorderGroups" to { it.reorderModelGroups(listOf("g")) },
            "primaryGroup" to { it.defaultPrimaryGroupId = "g" }, "subGroup" to { it.defaultSubGroupId = "g" },
            "voiceInputGroup" to { it.voiceInputGroupId = "g" }, "voiceOutputGroup" to { it.voiceOutputGroupId = "g" },
            "visionGroup" to { it.visionGroupId = "g" }, "useDefault" to { it.useAsDefault(entry) },
            "defaultInput" to { assertNull(it.ensureDefaultVoiceInputGroup()) },
            "defaultOutput" to { assertNull(it.ensureDefaultVoiceOutputGroup()) },
            "backupMerge" to { assertEquals(0 to 0, it.mergeBackupProviderConfig(ProviderConfig(instances = mutableListOf(instance)))) },
            "restoreSecret" to { assertFalse(it.restoreBackupProviderSecret(com.usesenko.app.backup.BackupSecrets.ProviderSecret(instanceId="p",apiKey="test"))) },
            "import" to { assertNull(it.importInstanceJSON("""{"providerType":"openAI","label":"Imported","apiKey":"test-secret","models":[{"modelId":"m"}]}""")) })
        for ((name, action) in actions) {
            val h = Fixture(); val before = h.storage.rows; val disk = h.storage.disk
            action(h.repository)
            assertEquals(name, before, h.storage.rows); assertEquals(name, disk, h.storage.disk)
            assertFalse(name, h.storage.events.contains("replace")); assertTrue(name, h.effects.isEmpty())
            assertEquals(name, "secret", h.values["apikey_p"]); assertFalse(name,h.repository.configLoaded.value)
            assertTrue(name,h.repository.config.value.instances.isEmpty())
        }
    }
    @Test fun coldPrimaryAndSubgroupSettersLoadBeforeTakingAWorkingCopy() {
        for (primary in listOf(true, false)) {
            val h = Fixture(false)
            if(primary) h.repository.defaultPrimaryGroupId = "g" else h.repository.defaultSubGroupId = "g"
            assertEquals("Persisted provider must survive", "Original", h.storage.rows.instances.single().label)
            assertTrue(h.repository.configLoaded.value)
        }
    }
    @Test fun coldPinHelpersPreservePreviouslyStoredPins() {
        val h = Fixture(false); h.repository.addAgentLoopEntry("extra")
        assertEquals(listOf("p/model", "extra"), h.repository.config.value.agentLoopModelEntryIds)
    }
    @Test fun failureThenRetryLoadsOriginalProvidersBeforeAddingNewOnes() {
        val h = Fixture(); h.repository.addInstance(instance); assertEquals(1,h.storage.rows.instances.size)
        h.storage.failureAt = null; h.storage.memory = h.storage.disk
        h.repository.addInstance(instance)
        assertEquals(listOf("p", "new"), h.repository.config.value.instances.map { it.id })
    }
    @Test fun loadedRemovalCanPersistAnIntentionallyEmptyConfigAndDeleteCredential() {
        val h = Fixture(false); h.repository.removeInstance("p")
        assertTrue(h.storage.rows.instances.isEmpty()); assertTrue(h.repository.configLoaded.value)
        assertFalse(h.values.containsKey("apikey_p"))
    }
    @Test fun failedLoadDoesNotRewriteGroupInputObjects() {
        val h = Fixture(); val supplied = group.copy(memberEntryIds = mutableListOf("a", "b"))
        h.repository.addGroup(supplied); h.repository.updateGroup(supplied)
        assertEquals(listOf("a", "b"), supplied.memberEntryIds); assertTrue(h.effects.isEmpty())
    }
    @Test fun publishedAddedGroupDoesNotAliasCallerMemberList() {
        val h = Fixture(false); val supplied = group.copy(id = "added", memberEntryIds = mutableListOf("p/model"))
        h.repository.addGroup(supplied); supplied.memberEntryIds.clear()
        assertEquals(listOf("p/model"), h.repository.group("added")!!.memberEntryIds)
    }
    @Test fun failedRemoveKeepsCredentialsAndRulesWithoutStorageWrites() {
        val h = Fixture(); h.repository.removeInstance("p")
        assertEquals("secret",h.values["apikey_p"]); assertEquals(listOf("p"),h.storage.rows.instances.map { it.id })
        assertFalse(h.storage.events.contains("replace")); assertTrue(h.effects.isEmpty())
    }
    @Test fun failedPersistenceStillDetachesPublishedGroupMembersFromCaller() {
        val h = Fixture(false); h.repository.ensureConfigLoaded(); h.storage.failureAt = "replace"
        val supplied = group.copy(id = "added",memberEntryIds=mutableListOf("p/model"))
        h.repository.addGroup(supplied); supplied.memberEntryIds.clear()
        assertEquals(listOf("p/model"),h.repository.group("added")!!.memberEntryIds)
    }

}
