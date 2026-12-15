package com.usesenko.app.ui.chat.blocks.checklist

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.OffsetDateTime
import java.time.ZoneOffset

class ChecklistBlockTest {
    private val zone = ZoneOffset.ofHours(-6)

    private fun fixture(name: String): String {
        val path = "shared/blocks/checklist/fixtures/$name"
        return (File("../../$path").takeIf { it.exists() } ?: File("../../../$path")).readText()
    }

    @Test fun parsesRemindersBlockAndDropsInvalidItems() {
        val block = ChecklistBlock.parse(fixture("valid.json"), zone)!!
        assertEquals("Groceries", block.title)
        assertEquals("apple-reminders", block.source)
        assertEquals("Groceries", block.list)
        assertEquals(listOf("Milk", "Eggs", "Numeric id", "Bread", "Bad due"), block.items.map { it.title })
        assertEquals(listOf("x-apple-reminder://1", "x-apple-reminder://2", null, null, null), block.items.map { it.id })
        assertEquals(listOf(false, true, false, false, false), block.items.map { it.done })
        assertEquals(OffsetDateTime.parse("2026-10-02T15:00:00Z").toInstant().toEpochMilli(), block.items[0].dueMs)
        assertNull(block.items[4].dueMs)
    }

    @Test fun modelAuthoredAndUnknownSourceAreLocal() {
        val local = ChecklistBlock.parse(fixture("local.json"), zone)!!
        assertNull(local.source)
        assertEquals(listOf(false, true, false), local.items.map { it.done })
        assertNull(ChecklistBlock.parse(fixture("unknown_source.json"), zone)!!.source)
    }

    @Test fun invalidBlocksFallBackToCode() {
        for (name in listOf("empty_items.json", "future_version.json", "malformed.json", "partial.txt", "oversize.json")) {
            assertNull(name, ChecklistBlock.parse(fixture(name), zone))
        }
    }

    @Test fun truncatesTitles() {
        val long = "a".repeat(300)
        val block = ChecklistBlock.parse("""{"title":"$long","items":[{"title":"$long"}]}""", zone)!!
        assertEquals(ChecklistBlock.MAX_BLOCK_TITLE, block.title!!.length)
        assertEquals(ChecklistBlock.MAX_TITLE, block.items[0].title.length)
    }

    @Test fun initialStateAppliesStoredTicks() {
        val block = ChecklistBlock.parse(fixture("local.json"), zone)!!
        assertEquals(listOf(true, false, false), ChecklistState.initial(block, mapOf(0 to true, 1 to false, 9 to true)))
    }

    @Test fun cardHeights() {
        val three = ChecklistBlock.parse(fixture("local.json"), zone)!!
        assertEquals(180, ChecklistLayout.cardHeightDp(three))
        val many = three.copy(items = List(15) { ChecklistItem(null, "i$it", false, null) })
        assertEquals(608, ChecklistLayout.cardHeightDp(many))
    }

    @Test fun topLevelCasesMatchSharedFixture() {
        val a = org.json.JSONObject(fixture("top_level.json")).getJSONArray("cases")
        assertTrue(a.length() > 10)
        for (i in 0 until a.length()) {
            val c = a.getJSONArray(i)
            assertEquals(c.getString(0), c.getBoolean(1), ChecklistBlock.parse(c.getString(0), ZoneOffset.UTC) != null)
        }
    }

    @Test fun limitsFilterBeforeCapping() {
        val block = ChecklistBlock.parse(fixture("limits.json"), ZoneOffset.UTC)!!
        assertEquals(50, block.items.size)
        assertEquals("Item 52", block.items.last().title)
        assertEquals("r52", block.items.last().id)
        assertEquals(16384, fixture("at_limit.json").toByteArray().size)
        assertEquals("Milk", ChecklistBlock.parse(fixture("at_limit.json"), ZoneOffset.UTC)!!.items.single().title)
    }

    @Test fun lenientFixtureTracksDateOnlyDue() {
        val block = ChecklistBlock.parse(fixture("lenient.json"), ZoneOffset.UTC)!!
        assertNull(block.title)
        assertNull(block.source)
        assertNull(block.list)
        assertEquals(7, block.items.size)
        val byTitle = block.items.filter { it.title != "Dup" }.associateBy { it.title }
        assertEquals(2, block.items.count { it.title == "Dup" })
        assertTrue(byTitle["Empty id"]!!.dueDateOnly)
        assertNull(byTitle["Empty id"]!!.id)
        assertFalse(byTitle["Local due"]!!.dueDateOnly)
        assertNull(byTitle["Null done"]!!.dueMs)
        assertEquals("Padded", byTitle["Padded"]!!.title)
        assertNull(byTitle["Padded"]!!.dueMs)
    }

    @Test fun dateOnlyDueIsWrittenBackAsDate() {
        val body = """{"v":1,"items":[{"title":"A","due":"2026-10-02"},{"title":"B","due":"2026-10-02T09:00:00Z"}]}"""
        val block = ChecklistBlock.parse(body, zone)!!
        val md = block.fencedMarkdown(zone)
        assertTrue(md, md.startsWith("```checklist\n") && md.endsWith("\n```"))
        assertTrue(md, md.contains("\"due\":\"2026-10-02\""))
        assertTrue(md, md.contains("\"due\":\"2026-10-02T03:00:00-06:00\""))
        assertEquals(block, ChecklistBlock.parse(md.removePrefix("```checklist\n").removeSuffix("\n```"), zone))
    }
}
