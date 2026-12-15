package com.usesenko.app.backup

import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Timestamps in backup records are ISO-8601 UTC strings on the wire; older numeric ones still read. */
class BackupEnvVarWireFormatTest {
    private val instant = 1_787_270_400_000L
    private val isoText = "2026-08-21T00:00:00Z"
    private val metas = ListSerializer(BackupEnvVarMeta.serializer())

    private fun metaList(vararg fields: Pair<String, Any?>): String = JsonArray(listOf(buildJsonObject {
        for ((key, value) in fields) when (value) {
            is String -> put(key, value)
            is Long -> put(key, value)
        }
    })).toString()

    @Test fun envVarCreatedAtIsWrittenAsIsoText() {
        val encoded = BackupFormat.json.encodeToString(metas, listOf(BackupEnvVarMeta("e1", "FOO", "n", instant)))
        assertTrue(encoded.contains("\"createdAt\":\"$isoText\""))
        assertFalse(encoded.contains("\"createdAt\":$instant"))
    }

    @Test fun envVarCreatedAtReadsIsoText() {
        val decoded = BackupFormat.json.decodeFromString(metas, metaList("id" to "e1", "key" to "FOO", "note" to "", "createdAt" to isoText))
        assertEquals(1, decoded.size)
        assertEquals("FOO", decoded.single().key)
        assertEquals(instant, decoded.single().createdAt)
    }

    @Test fun envVarCreatedAtStillReadsANumber() {
        val decoded = BackupFormat.json.decodeFromString(metas, metaList("id" to "e1", "key" to "BAR", "note" to "", "createdAt" to instant))
        assertEquals(1, decoded.size)
        assertEquals("BAR", decoded.single().key)
        assertEquals(instant, decoded.single().createdAt)
    }

    @Test fun aMissingCreatedAtReadsAsZero() {
        val decoded = BackupFormat.json.decodeFromString(metas, metaList("id" to "e1", "key" to "BAZ"))
        assertEquals(0L, decoded.single().createdAt)
    }

    @Test fun providerInstanceCreatedAtUsesTheSameIsoForm() {
        val instance = ProviderInstance(id = "i1", label = "L", providerType = ProviderType.openAI, credentialType = ProviderCredential.apiKey, createdAt = instant)
        val encoded = BackupFormat.json.encodeToString(ProviderInstance.serializer(), instance)
        assertTrue(encoded.contains("\"createdAt\":\"$isoText\""))
        assertEquals(instant, BackupFormat.json.decodeFromString(ProviderInstance.serializer(), encoded).createdAt)

        val legacy = buildJsonObject {
            put("id", "i1"); put("label", "L"); put("providerType", "openAI"); put("credentialType", "apiKey"); put("createdAt", instant)
        }.toString()
        assertEquals(instant, BackupFormat.json.decodeFromString(ProviderInstance.serializer(), legacy).createdAt)
    }

    @Test fun nullableSerializerWritesIsoOrNullAndReadsBothForms() {
        assertEquals(JsonPrimitive(isoText), BackupFormat.json.encodeToJsonElement(Iso8601MillisNullableSerializer, instant))
        assertEquals(JsonNull, BackupFormat.json.encodeToJsonElement(Iso8601MillisNullableSerializer, null))

        val reads = listOf(JsonPrimitive(isoText).toString() to instant, instant.toString() to instant, "null" to null)
        for ((wire, expected) in reads) {
            assertEquals(wire, expected, BackupFormat.json.decodeFromString(Iso8601MillisNullableSerializer, wire))
        }
    }
}
