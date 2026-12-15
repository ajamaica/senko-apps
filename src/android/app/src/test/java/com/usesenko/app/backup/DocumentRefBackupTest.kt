package com.usesenko.app.backup

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DocumentRefBackupTest {
    private val json = """{"kind":"slides","id":"s1","name":"Q3 \"Review\"\nx"}"""

    @Test
    fun exportWritesNestedObject() {
        val el = DocumentRefBackup.encode(json)
        assertEquals("slides", (el as JsonObject)["kind"]!!.let { (it as JsonPrimitive).content })
        assertEquals(listOf("kind", "id", "name"), el.keys.toList())
        assertEquals(json, DocumentRefBackup.decode(el))
    }

    @Test
    fun exportNullStaysNull() {
        assertEquals(JsonNull, DocumentRefBackup.encode(null))
        assertNull(DocumentRefBackup.decode(null))
        assertNull(DocumentRefBackup.decode(JsonNull))
    }

    @Test
    fun importReadsJsonStringShape() {
        assertEquals(json, DocumentRefBackup.decode(JsonPrimitive(json)))
    }

    @Test
    fun importReadsIosNestedSessionObject() {
        val line = """{"t":"SessionV2","v":1,"d":{"memoryEnabled":true,"session":{"id":"A",
            "documentRef":{"kind":"docs","id":"d9","name":"Plan"}}}}""".replace("\n", "")
        val d = BackupFormat.json.parseToJsonElement(line).jsonObject["d"]!!.jsonObject
        val merged = JsonObject(d.filterKeys { it != "session" } + d["session"]!!.jsonObject)
        assertEquals("""{"kind":"docs","id":"d9","name":"Plan"}""", DocumentRefBackup.decode(merged["documentRef"]))
    }

    @Test
    fun malformedIsIgnored() {
        assertNull(DocumentRefBackup.decode(JsonPrimitive("garbage")))
        assertNull(DocumentRefBackup.decode(JsonObject(mapOf("kind" to JsonPrimitive("docs")))))
    }
}
