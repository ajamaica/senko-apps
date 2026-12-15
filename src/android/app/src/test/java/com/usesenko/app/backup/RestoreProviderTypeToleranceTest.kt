package com.usesenko.app.backup

import com.usesenko.app.data.model.ProviderType
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Restoring providers from a package written by another build: an unknown type is kept as unsupported,
 * and only an instance that cannot be read at all is dropped (and counted).
 */
class RestoreProviderTypeToleranceTest {
    private fun instance(id: String, type: String, label: String = "P-$id"): JsonObject = buildJsonObject {
        put("id", id); put("label", label); put("providerType", type); put("credentialType", "apiKey"); put("isEnabled", true)
    }

    private fun config(instances: List<JsonElement>?, vararg extra: Pair<String, JsonElement>): String = JsonObject(buildMap {
        if (instances != null) put("instances", JsonArray(instances))
        put("modelEntries", JsonArray(emptyList()))
        put("modelGroups", JsonArray(emptyList()))
        putAll(extra)
    }).toString()

    private fun parse(instances: List<JsonElement>?, vararg extra: Pair<String, JsonElement>) =
        BackupImporter.parseProviderConfigLeniently(config(instances, *extra))

    @Test fun everyKnownTypeIsKept() {
        val types = listOf("openAIResponses", "anthropic", "gemini", "openAI", "openRouter", "xAI", "kimiCode", "openAI")
        val parsed = parse(types.mapIndexed { index, type -> instance(('a' + index).toString(), type) })
        assertEquals(8, parsed.config.instances.size)
        assertEquals(0, parsed.droppedInstances)
    }

    @Test fun everyProviderTypeNameReadsBackAsItself() {
        for (type in ProviderType.entries) {
            assertEquals(type, parse(listOf(instance("a", type.name))).config.instances.single().providerType)
        }
    }

    @Test fun onlyAntigravityAndUnsupportedAreUnusable() {
        assertTrue(ProviderType.openAIResponses.isUsable)
        assertFalse(ProviderType.antigravity.isUsable)
        assertFalse(ProviderType.unsupported.isUsable)
    }

    @Test fun aTypeFromANewerBuildBecomesUnsupportedAndIsKept() {
        val parsed = parse(listOf(instance("a", "someFutureProvider"), instance("b", "anthropic")))
        assertEquals(2, parsed.config.instances.size)
        assertEquals(0, parsed.droppedInstances)
        assertEquals(ProviderType.unsupported, parsed.config.instances.first { it.id == "a" }.providerType)
        assertEquals(ProviderType.anthropic, parsed.config.instances.first { it.id == "b" }.providerType)
    }

    @Test fun anUnknownTypeKeepsItsOtherFields() {
        val kept = parse(listOf(instance("a", "someFutureProvider", label = "My Relay"))).config.instances.single()
        assertEquals("a", kept.id)
        assertEquals("My Relay", kept.label)
    }

    @Test fun unreadableInstancesAreDroppedOneByOne() {
        val cases = listOf(
            Triple("missing required fields", listOf(buildJsonObject { put("id", "bad"); put("providerType", "openAI") }, instance("good", "anthropic")), "good"),
            Triple("not an object", listOf(JsonPrimitive("garbage"), instance("good", "openAI")), "good"),
            Triple(
                "unknown credential type",
                listOf(JsonObject(instance("a", "openAI", label = "L") + ("credentialType" to JsonPrimitive("futureCred"))), instance("b", "gemini")),
                "b",
            ),
        )
        for ((label, instances, keptId) in cases) {
            val parsed = parse(instances)
            assertEquals(label, listOf(keptId), parsed.config.instances.map { it.id })
            assertEquals(label, 1, parsed.droppedInstances)
        }
    }

    @Test fun otherTopLevelFieldsSurviveTheRewrite() {
        val parsed = parse(listOf(instance("a", "openAIResponses")), "defaultPrimaryGroupId" to JsonPrimitive("grp-1"))
        assertEquals("grp-1", parsed.config.defaultPrimaryGroupId)
    }

    @Test fun noInstancesOrAnEmptyListReadAsNone() {
        for (instances in listOf(null, emptyList<JsonElement>())) {
            val parsed = parse(instances)
            assertTrue(parsed.config.instances.isEmpty())
            assertEquals(0, parsed.droppedInstances)
        }
    }

    @Test fun decodedMapsUnknownNamesToUnsupported() {
        val table = mapOf(
            "openAI" to ProviderType.openAI,
            "openAIResponses" to ProviderType.openAIResponses,
            "antigravity" to ProviderType.antigravity,
            "nonesuch" to ProviderType.unsupported,
            "" to ProviderType.unsupported,
        )
        for ((raw, expected) in table) assertEquals(raw, expected, ProviderType.decoded(raw))
    }
}
