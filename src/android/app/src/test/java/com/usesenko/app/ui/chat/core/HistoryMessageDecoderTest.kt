package com.usesenko.app.ui.chat.core

import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.ui.chat.PastedMedia
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class HistoryMessageDecoderTest {

    private val media: File = kotlin.io.path.createTempDirectory("media").toFile()
    private val warnings = mutableListOf<String>()
    private val asked = mutableListOf<String?>()
    private val decoder = HistoryMessageDecoder(
        mediaRoot = media,
        visionPlaceholder = { path -> asked += path; "see $path" },
        warn = { warnings += it },
    )

    private fun row(parts: JSONArray, role: String = "user") =
        MessageEntity(id = "r", sessionId = "s", role = role, partsJson = parts.toString(), createdAt = 0, sortOrder = 0)

    private fun ref(rel: String, mime: String?, name: String? = null, linux: String? = null) =
        JSONObject().put("type", "mediaRef").put(
            "value",
            JSONObject().put("relativePath", rel).apply {
                if (mime != null) put("mimeType", mime)
                if (name != null) put("originalFileName", name)
                if (linux != null) put("linuxPath", linux)
            },
        )

    @Test
    fun `images carry the placeholder for their linux path`() {
        File(media, "a.png").writeBytes(byteArrayOf(1, 2))
        val m = decoder.decode(row(JSONArray().put(ref("a.png", "image/png", linux = "/var/senko/a.png")).put(ref("b.png", "image/png"))))
        assertEquals(listOf<String?>("/var/senko/a.png"), asked)
        assertEquals("see /var/senko/a.png", m.imageParts.single().noVisionPlaceholder)
        assertEquals("see /var/senko/a.png", (m.contentParts.single() as AgentContentPart.ImageData).noVisionPlaceholder)
    }

    @Test
    fun `an image without a linux path asks with null`() {
        File(media, "a.png").writeBytes(byteArrayOf(1))
        decoder.decode(row(JSONArray().put(ref("a.png", "image/png"))))
        assertEquals(listOf<String?>(null), asked)
    }

    @Test
    fun `a missing pasted file is reported and replaced`() {
        val m = decoder.decode(row(JSONArray().put(ref("p/9.txt", "text/plain", "Pasted#9.txt"))))
        assertEquals(PastedMedia.MISSING_PLACEHOLDER, m.content)
        assertEquals(listOf("[Paste] missing pasted file for p/9.txt — substituting placeholder"), warnings)
    }

    @Test
    fun `a text-plain ref that is not a paste is treated as a document`() {
        File(media, "n.txt").writeText("notes")
        val m = decoder.decode(row(JSONArray().put(ref("n.txt", "text/plain", "notes.txt"))))
        assertTrue(m.contentParts.isEmpty())
        assertEquals("", m.content)
    }

    @Test
    fun `refs without a relative path or value are ignored`() {
        val parts = JSONArray().put(ref("", "image/png")).put(JSONObject().put("type", "mediaRef"))
        val m = decoder.decode(row(parts))
        assertTrue(m.contentParts.isEmpty())
    }

    @Test
    fun `unknown part types are skipped`() {
        val parts = JSONArray().put(JSONObject().put("type", "future").put("value", "x")).put(JSONObject().put("type", "text").put("value", "t"))
        assertEquals("t", decoder.decode(row(parts)).content)
    }
}
