package com.usesenko.app.ui.chat.core

import android.net.Uri
import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.ToolBlockStatus
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Paths of [StoredChatDecoder] the VM-level characterisation cannot reach on
 * the JVM (real Uri creation, the parse-failure text). A fake Uri per file
 * lets the tests check exactly which file landed in which column.
 */
class StoredChatDecoderTest {

    private val media: File = kotlin.io.path.createTempDirectory("media").toFile()
    private val uris = LinkedHashMap<String, Uri>()
    private val warnings = mutableListOf<String>()

    private fun fakeUri(file: File): Uri = uris.getOrPut(file.name) { android.net.TestFileUri(file.path) }

    private val decoder = StoredChatDecoder(
        mediaRoot = media,
        fileUri = ::fakeUri,
        parseFailedText = { cls, len -> "unreadable $cls $len" },
        warn = { warnings += it },
    )

    private fun row(id: String, role: String, partsJson: String, error: String? = null) =
        MessageEntity(id = id, sessionId = "s", role = role, partsJson = partsJson, createdAt = 0, sortOrder = 0, errorInfo = error)

    private fun mediaRef(rel: String, mime: String, name: String?) =
        JSONObject().put("type", "mediaRef").put(
            "value",
            JSONObject().put("relativePath", rel).put("mimeType", mime).apply { if (name != null) put("originalFileName", name) },
        )

    private fun touch(rel: String) = File(media, rel).apply { parentFile?.mkdirs(); writeText("x") }

    @Test
    fun `media columns keep images first whatever the part order`() {
        touch("d.pdf"); touch("p.txt"); touch("a.jpg"); touch("b.png")
        val parts = JSONArray()
            .put(mediaRef("d.pdf", "application/pdf", "doc.pdf"))
            .put(JSONObject().put("type", "text").put("value", "caption"))
            .put(mediaRef("p.txt", "text/plain", "Pasted#1.txt"))
            .put(mediaRef("a.jpg", "image/jpeg", null))
            .put(mediaRef("b.png", "image/png", "B.png"))
        val m = decoder.decode(listOf(row("u", "user", parts.toString()))).single()
        assertEquals("caption", m.content)
        assertEquals(listOf("a.jpg", "B.png", "doc.pdf", "Pasted#1.txt"), m.attachmentNames)
        assertEquals(listOf(uris["a.jpg"], uris["b.png"]), m.imageUris)
        assertEquals(listOf(uris["d.pdf"], uris["p.txt"]), m.attachmentUris)
    }

    @Test
    fun `an image-only user message is kept`() {
        touch("a.jpg")
        val parts = JSONArray().put(mediaRef("a.jpg", "image/jpeg", null))
        assertEquals(1, decoder.decode(listOf(row("u", "user", parts.toString()))).size)
    }

    @Test
    fun `a document-only user message is dropped`() {
        // Only images count as visible content for a captionless user row.
        touch("d.pdf")
        val parts = JSONArray().put(mediaRef("d.pdf", "application/pdf", "d.pdf"))
        assertTrue(decoder.decode(listOf(row("u", "user", parts.toString()))).isEmpty())
    }

    @Test
    fun `unreadable rows show a short fixed text and are reported`() {
        val out = decoder.decode(listOf(row("bad", "assistant", "{not an array")))
        assertEquals("unreadable JSONException 13", out.single().content)
        assertEquals(1, warnings.size)
        assertTrue(warnings[0].startsWith("toChatMessages: failed to parse partsJson for id=bad len=13 role=assistant: JSONException"))
    }

    @Test
    fun `a row failing mid-way keeps the blocks read before the failure`() {
        val parts = JSONArray()
            .put(JSONObject().put("type", "text").put("value", "ok"))
            .put(JSONObject().put("type", "toolUse"))
        val m = decoder.decode(listOf(row("a", "assistant", parts.toString()))).single()
        assertTrue(m.content.startsWith("unreadable JSONException"))
        assertEquals(listOf("text_restored_a_0"), m.toolBlocks.map { it.id })
    }

    @Test
    fun `a malformed tool-result row contributes the results read before it broke`() {
        val results = JSONArray()
            .put(JSONObject().put("type", "toolResult").put("value", JSONObject().put("toolUseId", "t").put("output", "o").put("success", false)))
            .put(JSONObject().put("type", "toolResult"))
        val use = JSONArray().put(JSONObject().put("type", "toolUse").put("value", JSONObject().put("toolUseId", "t").put("name", "n")))
        val out = decoder.decode(listOf(row("a", "assistant", use.toString()), row("u", "user", results.toString())))
        assertEquals(ToolBlockStatus.FAILED, out[0].toolBlocks.single().toolStatus)
    }

    @Test
    fun `cancel markers`() {
        assertTrue(CancelMarkers.isCancelled(CancelMarkers.CURRENT + "x"))
        assertTrue(CancelMarkers.isCancelled("[cancelled by user]"))
        assertTrue(!CancelMarkers.isCancelled(" [cancelled by user]"))
    }

    // ── AssistantRunMerger ────────────────────────────────────────────────

    private fun a(id: String, text: String, vararg blockIds: String, error: String? = null) = ChatMessage(
        id = id, role = "assistant", content = text, error = error, sourceDbIds = listOf(id),
        toolBlocks = blockIds.map { com.usesenko.app.ui.chat.AssistantBlock(id = it, kind = "tool_use", toolTitle = "$id/$it") },
    )

    @Test
    fun `runs of three merge into one`() {
        val out = AssistantRunMerger.merge(listOf(a("1", "x", "t"), a("2", " ", "t", "u"), a("3", "z", "t")))
        val m = out.single()
        assertEquals("3", m.id)
        assertEquals("x\n\nz", m.content)
        assertEquals(listOf("u", "t"), m.toolBlocks.map { it.id })
        assertEquals("3/t", m.toolBlocks[1].toolTitle)
        assertEquals(listOf("1", "2", "3"), m.sourceDbIds)
    }

    @Test
    fun `user and system rows break a run`() {
        val sys = ChatMessage(id = "s", role = "system", content = "")
        val out = AssistantRunMerger.merge(listOf(a("1", "x"), sys, a("2", "y")))
        assertEquals(listOf("1", "s", "2"), out.map { it.id })
    }

    @Test
    fun `fields other than the merged ones come from the earlier row`() {
        val earlier = a("1", "x").copy(isCompactedHistory = true)
        val m = AssistantRunMerger.merge(listOf(earlier, a("2", "y", error = "e"))).single()
        assertTrue(m.isCompactedHistory)
        assertEquals("e", m.error)
    }

    @Test
    fun `a single message passes through untouched`() {
        val only = a("1", "x")
        assertSame(only, AssistantRunMerger.merge(listOf(only)).single())
        assertNull(AssistantRunMerger.merge(emptyList()).firstOrNull())
    }
}
