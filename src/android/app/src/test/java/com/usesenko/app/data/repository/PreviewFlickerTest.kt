package com.usesenko.app.data.repository

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The chat list's one-line preview of a message. A message with nothing to show gives null, so the row
 * keeps the preview it had instead of flickering to blank.
 */
class PreviewFlickerTest {
    private fun part(type: String, value: Any) = JSONObject().put("type", type).put("value", value)

    private fun preview(vararg parts: JSONObject): String? =
        ChatRepository.extractTextPreview(JSONArray(parts.toList()).toString())

    private fun text(value: String) = part("text", value)

    private fun toolUse(description: String? = null) =
        part("toolUse", JSONObject().put("name", "shell_execute").apply { if (description != null) put("description", description) })

    @Test fun aToolResultAloneGivesNoPreview() {
        val result = JSONObject()
            .put("toolUseId", "t1").put("name", "shell_execute").put("output", "git version 2.47.3").put("success", true)
            .put("snapshot", JSONObject().put("type", "text").put("text", "git version 2.47.3"))
        assertNull(preview(part("toolResult", result)))
    }

    @Test fun aToolCallGivesAPreview() {
        assertNotNull(preview(toolUse("Install Git")))
    }

    @Test fun markdownIsCleanedForThePreview() {
        val rows = listOf(
            "![A fluffy orange tabby cat](senko://workspace/cat.png)" to "A fluffy orange tabby cat",
            "![](senko://workspace/cat.png)" to "[Image]",
            "![](https://example.com/cat(1).png)" to "[Image]",
            "See [the cat](https://example.com/cat(1).png) now" to "See the cat now",
        )
        for ((input, expected) in rows) assertEquals(input, expected, preview(text(input)))
    }

    @Test fun textThatIsOnlyMarksOrSpaceGivesNoPreview() {
        assertNull(preview(text("**")))
        assertNull(preview(text("   ")))
        assertNull(preview())
    }

    @Test fun textWinsOverAnEarlierToolCall() {
        assertEquals("Git is installed.", preview(toolUse(), text("Git is installed.")))
    }

    @Test fun anImageAttachmentShowsAsImage() {
        assertEquals("[Image]", preview(part("mediaRef", JSONObject().put("kind", "image"))))
    }

    @Test fun theLastToolCallIsTheOneShown() {
        val shown = preview(toolUse("First"), toolUse("Second"))
        assertNotNull(shown)
        assertTrue(shown!!.contains("Second"))
    }
}
