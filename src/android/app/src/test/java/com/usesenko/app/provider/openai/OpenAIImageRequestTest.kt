package com.usesenko.app.provider.openai

import com.usesenko.app.data.model.LLMMessage
import okhttp3.MultipartBody
import okio.Buffer
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class OpenAIImageRequestTest {
    private val input = OpenAIImageRequest("prompt", 2, "1024x1024", "high")
    private val png = LLMMessage.ImagePart(byteArrayOf(1, 2, 3), "image/png")

    private fun fields(body: MultipartBody): List<Pair<String, String>> = body.parts
        .filter { !it.headers!!["Content-Disposition"]!!.contains("filename=") }
        .map { part ->
            val name = part.headers!!["Content-Disposition"]!!.substringAfter("name=\"").substringBefore('"')
            name to Buffer().also(part.body::writeTo).readUtf8()
        }

    @Test fun `JSON permits caller fields but always pins model`() {
        val nested = JSONObject().put("flag", true)
        val body = input.json("resolved", mapOf("model" to "wrong", "prompt" to "override", "n" to 0,
            "size" to null, "options" to nested), true)
        assertEquals("resolved", body.getString("model"))
        assertEquals("override", body.getString("prompt"))
        assertEquals(0, body.getInt("n"))
        assertTrue(body.has("size"))
        assertTrue(body.isNull("size"))
        assertSame(nested, body.getJSONObject("options"))
        assertEquals("b64_json", body.getString("response_format"))
    }

    @Test fun `fallback removes only the automatic response format`() {
        val before = input.json("model", emptyMap(), true)
        val after = input.json("model", emptyMap(), false)
        before.remove("response_format")
        assertTrue(before.similar(after))
        val explicit = input.json("model", mapOf("response_format" to null), false)
        assertTrue(explicit.has("response_format"))
        assertTrue(explicit.isNull("response_format"))
    }

    @Test fun `optional null values are omitted but empty strings and raw counts remain`() {
        val omitted = OpenAIImageRequest("", -1, null, null).json("model", emptyMap(), false)
        assertFalse(omitted.has("size"))
        assertFalse(omitted.has("quality"))
        assertEquals("", omitted.getString("prompt"))
        assertEquals(-1, omitted.getInt("n"))
        val empty = OpenAIImageRequest("", 0, "", "").json("model", emptyMap(), false)
        assertEquals("", empty.getString("size"))
        assertEquals("", empty.getString("quality"))
    }

    @Test fun `multipart preserves duplicate fields and protects model`() {
        val body = input.multipart("resolved", listOf(png),
            linkedMapOf("prompt" to "override", "n" to 9, "model" to "wrong", "size" to null), true)
        val fields = fields(body)
        assertEquals(listOf("resolved"), fields.filter { it.first == "model" }.map { it.second })
        assertEquals(listOf("prompt", "override"), fields.filter { it.first == "prompt" }.map { it.second })
        assertEquals(listOf("2", "9"), fields.filter { it.first == "n" }.map { it.second })
        assertEquals(listOf("1024x1024", ""), fields.filter { it.first == "size" }.map { it.second })
    }

    @Test fun `multipart null and JSON null keep distinct text representations`() {
        val body = input.multipart("model", listOf(png), linkedMapOf("empty" to null,
            "json-null" to JSONObject.NULL, "enabled" to true, "nested" to JSONArray().put("a")), false)
        val fields = fields(body).toMap()
        assertEquals("", fields["empty"])
        assertEquals("null", fields["json-null"])
        assertEquals("true", fields["enabled"])
        assertEquals("[\"a\"]", fields["nested"])
        assertFalse(fields.containsKey("response_format"))
    }

    @Test fun `all reference images keep bytes MIME types order and field naming`() {
        val images = listOf(png, png.copy(data = byteArrayOf(4, 5), mimeType = "image/jpeg"),
            png.copy(mimeType = "application/octet-stream"))
        val parts = input.multipart("model", images, emptyMap(), false).parts.takeLast(3)
        for ((index, part) in parts.withIndex()) {
            val expectedField = if (index == 0) "image" else "image[]"
            assertTrue(part.headers!!["Content-Disposition"]!!.contains("name=\"$expectedField\""))
            assertTrue(part.headers!!["Content-Disposition"]!!.contains("filename=\"image$index.${images[index].mimeType.substringAfter('/')}\""))
            assertEquals(images[index].mimeType, part.body.contentType().toString())
            assertArrayEquals(images[index].data, Buffer().also(part.body::writeTo).readByteArray())
        }
    }

    @Test fun `malformed image MIME type fails during payload construction`() {
        assertThrows(IllegalArgumentException::class.java) {
            input.multipart("model", listOf(png.copy(mimeType = "not a media type")), emptyMap(), false)
        }
    }

    @Test fun `managed generation uses service model without automatic format`() {
        val body = input.managed()
        assertEquals("senko-image", body.getString("model"))
        assertEquals("prompt", body.getString("prompt"))
        assertEquals(2, body.getInt("n"))
        assertEquals("1024x1024", body.getString("size"))
        assertEquals("high", body.getString("quality"))
        assertFalse(body.has("response_format"))
        assertFalse(body.has("images"))
    }

    @Test fun `managed editing encodes each reference once and preserves metadata`() {
        val seen = mutableListOf<ByteArray>()
        val images = listOf(png, png.copy(data = byteArrayOf(4), mimeType = "image/jpeg"))
        val body = input.managedEdit(images) {
            seen.add(it)
            java.util.Base64.getEncoder().encodeToString(it)
        }
        assertEquals(2, seen.size)
        assertSame(images[0].data, seen[0])
        assertSame(images[1].data, seen[1])
        assertEquals("AQID", body.getJSONArray("images").getJSONObject(0).getString("data"))
        assertEquals("BA==", body.getJSONArray("images").getJSONObject(1).getString("data"))
        assertEquals("image/jpeg", body.getJSONArray("images").getJSONObject(1).getString("mime_type"))
        assertEquals("senko-image", body.getString("model"))
    }

    @Test fun `image inputs and caller extras are not mutated by encoding`() {
        val extras = linkedMapOf<String, Any?>("model" to "wrong", "size" to null)
        input.json("resolved", extras, true)
        input.multipart("resolved", listOf(png), extras, true)
        assertEquals(mapOf("model" to "wrong", "size" to null), extras)
        assertArrayEquals(byteArrayOf(1, 2, 3), png.data)
    }
}
