package com.usesenko.app.data.model

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AgentToolJsonTest {
    private fun tool(required: List<String> = emptyList(), order: List<String>? = null) = AgentToolDefinition(
        "lookup", "Find a value", linkedMapOf("query" to AgentToolParam("string", "Search", listOf("a", "b"))), required, order)
    private fun all(tool: AgentToolDefinition): List<JSONObject> = listOf(
        tool.toOpenAIJson(), tool.toResponsesJson(), tool.toAnthropicJson(), tool.toGeminiJson())
    private fun schema(json: JSONObject): JSONObject {
        val declaration = json.optJSONObject("function") ?: json
        return declaration.optJSONObject("parameters") ?: declaration.getJSONObject("input_schema")
    }

    @Test fun chatWrapsTheFunctionWhileResponsesIsFlat() {
        val t = tool(); val chat = t.toOpenAIJson(); val responses = t.toResponsesJson()
        assertEquals(setOf("type", "function"), chat.keySet()); assertEquals("function", chat.getString("type"))
        assertEquals(setOf("name", "description", "parameters"), chat.getJSONObject("function").keySet())
        assertEquals(setOf("type", "name", "description", "parameters"), responses.keySet())
        assertEquals("function", responses.getString("type"))
        responses.remove("type"); assertTrue(chat.getJSONObject("function").similar(responses))
    }

    @Test fun anthropicAndGeminiUseTheirOwnSchemaKeysAndTypes() {
        val t = tool()
        assertEquals(setOf("name", "description", "input_schema"), t.toAnthropicJson().keySet())
        assertEquals(setOf("name", "description", "parameters"), t.toGeminiJson().keySet())
        assertEquals("object", schema(t.toAnthropicJson()).getString("type"))
        assertEquals("OBJECT", schema(t.toGeminiJson()).getString("type"))
        assertEquals("STRING", schema(t.toGeminiJson()).getJSONObject("properties").getJSONObject("query").getString("type"))
    }

    @Test fun emptyPropertiesRemainObjectsAndEmptyRequiredIsOmitted() {
        for (json in all(AgentToolDefinition("", "", emptyMap()))) {
            assertEquals(0, schema(json).getJSONObject("properties").length()); assertFalse(schema(json).has("required"))
            val declaration = json.optJSONObject("function") ?: json
            assertEquals("", declaration.getString("name")); assertEquals("", declaration.getString("description"))
        }
    }

    @Test fun requiredRetainsDuplicateUnknownNamesAndOrder() {
        val names = listOf("query", "unknown", "query")
        for (json in all(tool(required = names))) assertTrue(JSONArray(names).similar(schema(json).getJSONArray("required")))
    }

    @Test fun propertyOrderingIsGeminiOnlyAndDistinguishesNullFromEmpty() {
        assertFalse(schema(tool().toGeminiJson()).has("propertyOrdering"))
        for (order in listOf(emptyList(), listOf("unknown", "query", "query"))) {
            val encoded = all(tool(order = order))
            assertTrue(encoded.take(3).none { schema(it).has("propertyOrdering") })
            assertTrue(JSONArray(order).similar(schema(encoded.last()).getJSONArray("propertyOrdering")))
        }
    }

    @Test fun enumDistinguishesAbsentAndExplicitlyEmptyValues() {
        for (gemini in listOf(false, true)) {
            fun encode(p: AgentToolParam) = if (gemini) p.toGeminiJson() else p.toJson()
            assertFalse(encode(AgentToolParam("string", "")).has("enum"))
            assertEquals(0, encode(AgentToolParam("string", "", emptyList())).getJSONArray("enum").length())
            val values = listOf("", "é", "e\u0301", "😀", "x\u0000y", "a", "a")
            assertTrue(JSONArray(values).similar(encode(AgentToolParam("string", "", values)).getJSONArray("enum")))
        }
    }

    @Test fun arbitraryParameterTypesKeepExistingUnicodeUppercasing() {
        for ((type, uppercase) in listOf("sTrInG" to "STRING", "ß" to "SS", "iı" to "II", "" to "", "array<object>" to "ARRAY<OBJECT>")) {
            val p = AgentToolParam(type, "description")
            assertEquals(type, p.toJson().getString("type")); assertEquals(uppercase, p.toGeminiJson().getString("type"))
        }
    }

    @Test fun namesDescriptionsAndPropertyKeysArePreservedVerbatim() {
        val text = "é e\u0301 😀\n\u0000"
        val t = AgentToolDefinition(text, text, mapOf(text to AgentToolParam("string", text)))
        for (json in all(t)) {
            val declaration = json.optJSONObject("function") ?: json
            assertEquals(text, declaration.getString("name")); assertEquals(text, declaration.getString("description"))
            assertEquals(text, schema(json).getJSONObject("properties").getJSONObject(text).getString("description"))
        }
    }

    @Test fun eachEncodingOwnsItsJsonAndArrayObjects() {
        val required = mutableListOf("query"); val order = mutableListOf("query"); val enums = mutableListOf("a")
        val t = AgentToolDefinition("lookup", "desc", mapOf("query" to AgentToolParam("string", "Search", enums)), required, order)
        val encoded = all(t)
        val pristine = encoded.map { JSONObject(it.toString()) }
        encoded.first().getJSONObject("function").put("leak", true)
        schema(encoded[1]).getJSONObject("properties").getJSONObject("query").put("description", "mutated")
        encoded[2].put("eager_input_streaming", true).put("cache_control", JSONObject())
        schema(encoded[3]).getJSONArray("required").put("injected")
        val again = all(t)
        for (i in again.indices) assertTrue(pristine[i].similar(again[i]))
        required.add("later"); order.add("later"); enums.add("later")
        for (json in again) {
            assertEquals(1, schema(json).getJSONArray("required").length())
            assertEquals(1, schema(json).getJSONObject("properties").getJSONObject("query").getJSONArray("enum").length())
        }
        assertEquals(1, schema(again.last()).getJSONArray("propertyOrdering").length())
    }
}
