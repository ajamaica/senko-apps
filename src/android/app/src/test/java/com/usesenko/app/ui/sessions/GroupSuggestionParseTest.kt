package com.usesenko.app.ui.sessions

import com.usesenko.app.data.db.FolderEntity
import com.usesenko.app.ui.sessions.SessionListViewModel.GroupSuggestion
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Reading the model's "merge into a folder or create one" reply when grouping chats. */
class GroupSuggestionParseTest {

    private fun folder(id: String, name: String, updatedAt: Long = 0) =
        FolderEntity(id = id, name = name, createdAt = 0, updatedAt = updatedAt)

    private val folders = listOf(folder("f-work", "Work", 100), folder("f-trip", "Trip Planning", 200))

    private fun reply(vararg fields: Pair<String, String>) = JSONObject(fields.toMap()).toString()

    private fun parse(text: String, list: List<FolderEntity> = folders) =
        SessionListViewModel.parseGroupSuggestion(text, list)

    @Test
    fun `merging names an existing folder`() {
        assertEquals(
            GroupSuggestion.Merge("f-work", "Work"),
            parse(reply("decision" to "merge", "folder" to "Work")),
        )
    }

    @Test
    fun `folder names match without regard to case or surrounding spaces`() {
        assertEquals(
            GroupSuggestion.Merge("f-work", "Work"),
            parse(reply("decision" to "merge", "folder" to "  wORk ")),
        )
    }

    @Test
    fun `among folders with the same name the most recently updated wins`() {
        val twins = listOf(folder("f-old", "Work", 10), folder("f-new", "Work", 999))
        assertEquals(
            GroupSuggestion.Merge("f-new", "Work"),
            parse(reply("decision" to "merge", "folder" to "Work"), twins),
        )
    }

    @Test
    fun `merging into a folder that does not exist creates it`() {
        assertEquals(
            GroupSuggestion.Create("Nonexistent", null),
            parse(reply("decision" to "merge", "folder" to "Nonexistent")),
        )
    }

    @Test
    fun `creating keeps the name and description`() {
        assertEquals(
            GroupSuggestion.Create("Travel", "Flights and hotels"),
            parse(reply("decision" to "create", "name" to "Travel", "description" to "Flights and hotels")),
        )
    }

    @Test
    fun `a reply wrapped in prose and a code fence is still read`() {
        val fence = "`".repeat(3)
        val json = reply("decision" to "create", "name" to "阅读笔记", "description" to "读书与文章摘录")
        val text = "Sure! Here is my suggestion:\n${fence}json\n$json\n$fence\nHope that helps."
        assertEquals(GroupSuggestion.Create("阅读笔记", "读书与文章摘录"), parse(text))
    }

    @Test
    fun `a long description is cut to the stored maximum`() {
        val result = parse(reply("decision" to "create", "name" to "N", "description" to "x".repeat(500)))
        assertEquals(FolderEntity.DESC_MAX_CHARS, (result as GroupSuggestion.Create).description!!.length)
    }

    @Test
    fun `a blank description is dropped`() {
        assertEquals(
            GroupSuggestion.Create("N", null),
            parse(reply("decision" to "create", "name" to "N", "description" to "   ")),
        )
    }

    @Test
    fun `creating without a name gives no suggestion`() {
        assertNull(parse(reply("decision" to "create", "description" to "no name here")))
    }

    @Test
    fun `an unreadable reply gives no suggestion`() {
        val truncated = """{"decision": "create", "name": "Tra"""
        for (text in listOf("I could not decide.", "", "{ broken", truncated)) {
            assertNull("reply <$text>", parse(text))
        }
    }

    @Test
    fun `a bare folder without a decision proposes creating it`() {
        val result = parse(reply("folder" to "Ideas"))
        assertEquals("Ideas", (result as GroupSuggestion.Create).name)
    }
}
