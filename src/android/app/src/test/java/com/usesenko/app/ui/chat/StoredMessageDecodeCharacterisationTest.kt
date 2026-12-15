package com.usesenko.app.ui.chat

import com.usesenko.app.data.db.MessageEntity
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Characterisation of how persisted message rows (parts_json) become chat
 * bubbles (`toChatMessages`) and model history (`toLLMMessage`). Recorded on
 * the pre-rewrite ChatViewModel and kept green across the rewrite; parts_json
 * is shared with iOS, so these shapes must not drift.
 */
class StoredMessageDecodeCharacterisationTest {

    private val media: File = kotlin.io.path.createTempDirectory("media").toFile()
    private val vm = ChatVmHarness.decoderVm(media)

    private var order = 0
    private fun row(
        id: String,
        role: String,
        parts: JSONArray,
        reasoning: String? = null,
        error: String? = null,
    ) = MessageEntity(
        id = id,
        sessionId = "s",
        role = role,
        partsJson = parts.toString(),
        createdAt = 0L,
        sortOrder = order++,
        reasoningContent = reasoning,
        errorInfo = error,
    )

    private fun text(v: String) = JSONObject().put("type", "text").put("value", v)
    private fun toolUse(id: String, name: String, input: String, extra: Map<String, String> = emptyMap()) =
        JSONObject().put("type", "toolUse").put(
            "value",
            JSONObject().put("toolUseId", id).put("name", name).put("input", input).apply {
                extra.forEach { (k, v) -> put(k, v) }
            },
        )
    private fun toolResult(id: String, output: String, success: Boolean) =
        JSONObject().put("type", "toolResult").put(
            "value",
            JSONObject().put("toolUseId", id).put("name", "x").put("output", output).put("success", success),
        )
    private fun mediaRef(rel: String, mime: String, name: String? = null, linux: String? = null) =
        JSONObject().put("type", "mediaRef").put(
            "value",
            JSONObject().put("relativePath", rel).put("mimeType", mime).apply {
                if (name != null) put("originalFileName", name)
                if (linux != null) put("linuxPath", linux)
            },
        )
    private fun arr(vararg o: JSONObject) = JSONArray().apply { o.forEach { put(it) } }
    private fun file(rel: String, body: String = "x"): File =
        File(media, rel).also { it.parentFile?.mkdirs(); it.writeText(body) }

    private fun decode(vararg rows: MessageEntity): List<ChatMessage> = with(vm) { rows.toList().toChatMessages() }
    private fun history(row: MessageEntity): LLMMessage = with(vm) { row.toLLMMessage() }

    // ── toChatMessages ────────────────────────────────────────────────────

    @Test
    fun `user text becomes a bubble with no blocks`() {
        val out = decode(row("u1", "user", arr(text("hi"), text(" there"))))
        assertEquals(1, out.size)
        assertEquals("hi there", out[0].content)
        assertTrue(out[0].toolBlocks.isEmpty())
        assertEquals(listOf("u1"), out[0].sourceDbIds)
    }

    @Test
    fun `system reminders are stripped and a reminder-only user row disappears`() {
        val out = decode(
            row("u1", "user", arr(text("<system-reminder>secret</system-reminder>"))),
            row("u2", "user", arr(text("ask \n<system-reminder>a\nb</system-reminder>\n now"))),
        )
        assertEquals(1, out.size)
        assertEquals("asknow", out[0].content)
    }

    @Test
    fun `text untouched by stripping is not trimmed`() {
        val out = decode(row("u1", "user", arr(text("  padded  "))))
        assertEquals("  padded  ", out[0].content)
    }

    @Test
    fun `attached-files xml is hidden from the bubble`() {
        val out = decode(
            row("u1", "user", arr(text("look\n<user-attached-files>\n<file/>\n</user-attached-files>"))),
            row("u2", "user", arr(text("cut <user-attached-files> never closed"))),
        )
        assertEquals("look", out[0].content)
        assertEquals("cut", out[1].content)
    }

    @Test
    fun `tool-result-only user rows are dropped and their results merge into tool blocks`() {
        val out = decode(
            row("a1", "assistant", arr(toolUse("t1", "shell_execute", "{\"command\":\"ls\"}", mapOf("description" to "List"))), reasoning = "hmm"),
            row("u1", "user", arr(toolResult("t1", "out", true))),
        )
        assertEquals(1, out.size)
        val blocks = out[0].toolBlocks
        assertEquals(listOf("thinking_restored_a1", "t1"), blocks.map { it.id })
        assertEquals("thinking", blocks[0].kind)
        assertEquals("hmm", blocks[0].content)
        assertEquals("Thinking", blocks[0].toolTitle)
        assertEquals(ToolBlockStatus.SUCCESS, blocks[0].toolStatus)
        assertEquals("tool_use", blocks[1].kind)
        assertEquals("shell_execute", blocks[1].toolName)
        assertEquals("List", blocks[1].toolTitle)
        assertEquals("{\"command\":\"ls\"}", blocks[1].toolArgs)
        assertEquals("out", blocks[1].content)
        assertEquals(ToolBlockStatus.SUCCESS, blocks[1].toolStatus)
    }

    @Test
    fun `tool status follows the matching result`() {
        val out = decode(
            row(
                "a1", "assistant",
                arr(
                    toolUse("ok", "n", "{}"),
                    toolUse("bad", "n", "{}"),
                    toolUse("cx", "n", "{}"),
                    toolUse("legacy", "n", "{}"),
                    toolUse("none", "n", "{}"),
                    toolUse("cxok", "n", "{}"),
                ),
            ),
            row(
                "u1", "user",
                arr(
                    toolResult("ok", "fine", true),
                    toolResult("bad", "boom", false),
                    toolResult("cx", ChatViewModel.CANCELLED_MARKER + " tail", false),
                    toolResult("legacy", "[cancelled by user] x", false),
                    toolResult("cxok", ChatViewModel.CANCELLED_MARKER, true),
                ),
            ),
        )
        val status = out[0].toolBlocks.associate { it.id to it.toolStatus }
        assertEquals(ToolBlockStatus.SUCCESS, status["ok"])
        assertEquals(ToolBlockStatus.FAILED, status["bad"])
        assertEquals(ToolBlockStatus.CANCELLED, status["cx"])
        assertEquals(ToolBlockStatus.CANCELLED, status["legacy"])
        assertEquals(ToolBlockStatus.SUCCESS, status["none"])
        assertEquals(ToolBlockStatus.SUCCESS, status["cxok"])
        assertEquals("", out[0].toolBlocks.first { it.id == "none" }.content)
    }

    @Test
    fun `tool output keeps only the last 80 lines`() {
        val output = (1..100).joinToString("\n") { "line$it" }
        val out = decode(
            row("a1", "assistant", arr(toolUse("t", "n", "{}"))),
            row("u1", "user", arr(toolResult("t", output, true))),
        )
        val lines = out[0].toolBlocks[0].content.lines()
        assertEquals(80, lines.size)
        assertEquals("line21", lines.first())
        assertEquals("line100", lines.last())
    }

    @Test
    fun `tool block carries page url, image path and thought signature`() {
        val out = decode(
            row(
                "a1", "assistant",
                arr(
                    toolUse("t", "browser_use", "{}", mapOf("pageURL" to "https://x", "imageFilePath" to "/p.jpg", "thoughtSignature" to "sig")),
                    toolUse("e", "browser_use", "{}", mapOf("pageURL" to "", "imageFilePath" to "", "thoughtSignature" to "")),
                ),
            ),
        )
        val (t, e) = out[0].toolBlocks
        assertEquals("https://x", t.browserURL)
        assertEquals("/p.jpg", t.imageFilePath)
        assertEquals("sig", t.thoughtSignature)
        assertNull(e.browserURL)
        assertNull(e.imageFilePath)
        assertNull(e.thoughtSignature)
    }

    @Test
    fun `thinking tool-use ids are skipped`() {
        val out = decode(row("a1", "assistant", arr(toolUse("thinking_1", "n", "{}"), text("ok"))))
        assertEquals(listOf("text_restored_a1_0"), out[0].toolBlocks.map { it.id })
    }

    @Test
    fun `assistant text parts become ordered text blocks`() {
        val out = decode(row("a1", "assistant", arr(text("one"), toolUse("t", "n", "{}"), text("two"))))
        assertEquals("onetwo", out[0].content)
        assertEquals(listOf("text_restored_a1_0", "t", "text_restored_a1_1"), out[0].toolBlocks.map { it.id })
        assertEquals("two", out[0].toolBlocks[2].content)
    }

    @Test
    fun `an assistant row with nothing visible is dropped`() {
        val out = decode(row("a1", "assistant", arr(text("<system-reminder>x</system-reminder>"))))
        assertTrue(out.isEmpty())
    }

    @Test
    fun `consecutive assistant rows merge into one bubble`() {
        val out = decode(
            row("a1", "assistant", arr(text("first"), toolUse("t1", "n", "{}"))),
            row("a2", "assistant", arr(toolUse("t1", "n", "{\"v\":2}"), text("second")), error = "boom"),
            row("u1", "user", arr(text("next"))),
            row("a3", "assistant", arr(text(""), toolUse("t9", "n", "{}"))),
            row("a4", "assistant", arr(text("tail"))),
        )
        assertEquals(listOf("a2", "u1", "a4"), out.map { it.id })
        val merged = out[0]
        assertEquals("first\n\nsecond", merged.content)
        assertEquals(listOf("a1", "a2"), merged.sourceDbIds)
        assertEquals("boom", merged.error)
        // Duplicate block ids keep the LAST occurrence, at its last position.
        assertEquals(listOf("text_restored_a1_0", "t1", "text_restored_a2_0"), merged.toolBlocks.map { it.id })
        assertEquals("{\"v\":2}", merged.toolBlocks[1].toolArgs)
        assertEquals("tail", out[2].content)
        assertEquals(listOf("a3", "a4"), out[2].sourceDbIds)
    }

    @Test
    fun `merge keeps the earlier error when the later row has none`() {
        val out = decode(
            row("a1", "assistant", arr(text("x")), error = "early"),
            row("a2", "assistant", arr(text("y"))),
        )
        assertEquals("early", out.single().error)
    }

    @Test
    fun `blank persisted errors become null`() {
        val out = decode(row("a1", "assistant", arr(text("x")), error = "   "))
        assertNull(out[0].error)
    }

    // Restoring EXISTING media files needs android.net.Uri.fromFile, which
    // is a null-returning stub on the JVM, so the image-first column order is
    // pinned on the extracted decoder instead (StoredChatDecoderTest).

    @Test
    fun `media refs on assistant rows are ignored`() {
        file("img/a.jpg")
        val out = decode(row("a1", "assistant", arr(mediaRef("img/a.jpg", "image/jpeg"), text("x"))))
        assertTrue(out[0].imageUris.isEmpty())
    }

    @Test
    fun `a user row with only a missing image is dropped`() {
        val out = decode(row("u1", "user", arr(mediaRef("nope.jpg", "image/jpeg"))))
        assertTrue(out.isEmpty())
    }

    // ── toLLMMessage ──────────────────────────────────────────────────────

    @Test
    fun `roles map user to USER and everything else to ASSISTANT`() {
        assertEquals(LLMMessage.Role.USER, history(row("1", "user", arr(text("a")))).role)
        assertEquals(LLMMessage.Role.ASSISTANT, history(row("2", "assistant", arr(text("a")))).role)
        assertEquals(LLMMessage.Role.ASSISTANT, history(row("3", "system", arr(text("a")))).role)
    }

    @Test
    fun `history keeps text, reminders, ids and reasoning`() {
        val m = history(row("9", "assistant", arr(text("a "), text("<system-reminder>r</system-reminder>")), reasoning = "why"))
        assertEquals("a <system-reminder>r</system-reminder>", m.content)
        assertEquals(2, m.contentParts.size)
        assertEquals("9", m.dbMessageId)
        assertEquals("why", m.reasoningContent)
    }

    @Test
    fun `attached-files xml reaches parts but not content`() {
        val m = history(row("1", "user", arr(text("cap"), text("<user-attached-files>x</user-attached-files>"))))
        assertEquals("cap", m.content)
        assertEquals(
            listOf("cap", "<user-attached-files>x</user-attached-files>"),
            m.contentParts.map { (it as AgentContentPart.Text).text },
        )
    }

    @Test
    fun `tool use and result parts round-trip`() {
        val m = history(
            row(
                "1", "assistant",
                arr(
                    toolUse("t1", "shell_execute", "{\"command\":\"ls\"}", mapOf("thoughtSignature" to "s")),
                    toolUse("t2", "x", "not json"),
                    toolResult("t1", "out", false),
                ),
            ),
        )
        val use = m.contentParts[0] as AgentContentPart.ToolUse
        assertEquals("t1", use.id)
        assertEquals("ls", use.input.getString("command"))
        assertEquals("s", use.thoughtSignature)
        val bad = m.contentParts[1] as AgentContentPart.ToolUse
        assertEquals(0, bad.input.length())
        assertNull(bad.thoughtSignature)
        val res = m.contentParts[2] as AgentContentPart.ToolResult
        assertEquals("out", res.content)
        assertTrue(res.isError)
        assertEquals("", m.content)
    }

    @Test
    fun `pasted refs inline their text, or a placeholder when missing`() {
        file("p/1.txt", "BODY")
        val m = history(
            row(
                "1", "user",
                arr(
                    text("before "),
                    mediaRef("p/1.txt", "text/plain", "Pasted#1.txt"),
                    mediaRef("p/2.txt", "text/plain", "Pasted#2.txt"),
                    text(" after"),
                ),
            ),
        )
        assertEquals("before BODY" + PastedMedia.MISSING_PLACEHOLDER + " after", m.content)
        assertEquals(4, m.contentParts.size)
    }

    @Test
    fun `non-image documents are not re-inlined`() {
        file("d/x.pdf")
        val m = history(row("1", "user", arr(text("t"), mediaRef("d/x.pdf", "application/pdf", "x.pdf"))))
        assertEquals(1, m.contentParts.size)
        assertTrue(m.imageParts.isEmpty())
    }

    @Test
    fun `images are re-inlined with their linux path`() {
        ChatVmHarness.set(vm, "currentModel", LLMModel(id = "m", displayName = "m", provider = "p", inputModalities = listOf("image")))
        file("i/a.png", "PNG")
        val m = history(
            row(
                "1", "user",
                arr(
                    mediaRef("i/a.png", "image/png", linux = "/var/senko/attachments/uploads/a.png"),
                    mediaRef("i/missing.png", "image/png"),
                ),
            ),
        )
        assertEquals(1, m.imageParts.size)
        assertEquals("image/png", m.imageParts[0].mimeType)
        assertEquals("/var/senko/attachments/uploads/a.png", m.imageParts[0].linuxPath)
        assertNull(m.imageParts[0].noVisionPlaceholder)
        val part = m.contentParts.single() as AgentContentPart.ImageData
        assertEquals("PNG", String(part.data))
    }

    @Test
    fun `a ref without a mime type is treated as a jpeg`() {
        ChatVmHarness.set(vm, "currentModel", LLMModel(id = "m", displayName = "m", provider = "p", inputModalities = listOf("image")))
        file("i/b", "B")
        val ref = JSONObject().put("type", "mediaRef").put("value", JSONObject().put("relativePath", "i/b"))
        val m = history(row("1", "user", arr(ref)))
        assertEquals("image/jpeg", m.imageParts.single().mimeType)
    }

    @Test
    fun `malformed parts fall back to the raw json as text`() {
        val raw = MessageEntity(id = "1", sessionId = "s", role = "user", partsJson = "{oops", createdAt = 0, sortOrder = 0)
        val m = history(raw)
        assertEquals("{oops", m.content)
        assertEquals("{oops", (m.contentParts.single() as AgentContentPart.Text).text)
    }

    @Test
    fun `a part that fails mid-row keeps the earlier parts and appends the raw json`() {
        // Quirk, pinned: the catch overwrites `content` with the raw JSON but
        // APPENDS it to the parts already collected, so the model sees the
        // good prefix twice (once parsed, once inside the raw JSON).
        val parts = arr(text("ok"), JSONObject().put("type", "toolUse"))
        val m = history(row("1", "assistant", parts))
        assertEquals(parts.toString(), m.content)
        assertEquals(
            listOf("ok", parts.toString()),
            m.contentParts.map { (it as AgentContentPart.Text).text },
        )
    }
}
