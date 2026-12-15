package com.usesenko.app.office.core

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** senko-docs output never escapes `/` (SPEC B.12), pinned by agent/output-strings.json. */
class DocsJsonTest {
    @Test fun sharedOutputStrings() {
        @Suppress("UNCHECKED_CAST")
        val cases = (OfficeFixtures.json("agent/output-strings.json") as Map<String, Any?>)["cases"] as List<Map<String, Any?>>
        assertEquals(13, cases.size)
        for (c in cases) {
            val name = c["name"] as String
            assertEquals(name, c["json"], DocsJson.quote(c["value"] as String))
            assertEquals(name, c["value"], JSONArray("[${c["json"]}]").getString(0))
        }
    }

    @Test fun layoutIsOrgJsons() {
        val data = JSONObject().put("path", "/var/senko/shared/Documents/A B.docx").put("opened", true).put("blocks", 2)
            .put("changed", JSONArray(listOf("1-abc", "2-def"))).put("empty", JSONArray()).put("nested", JSONObject())
        val pretty = DocsJson.write(data, 2)
        assertFalse(pretty.contains("\\/"))
        assertEquals(data.toString(2).replace("\\/", "/"), pretty)
        assertEquals(data.toString().replace("\\/", "/"), DocsJson.write(data))
        assertEquals("[]", DocsJson.write(JSONArray()))
        assertEquals("\"a\\u0001b\"", DocsJson.quote("a\u0001b"))
    }
}
