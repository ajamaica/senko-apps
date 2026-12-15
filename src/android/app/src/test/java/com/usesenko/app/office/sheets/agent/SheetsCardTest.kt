package com.usesenko.app.office.sheets.agent

import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.ui.chat.blocks.RichBlockRegistry
import com.usesenko.app.ui.chat.blocks.spreadsheet.SpreadsheetBlockModel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The `spreadsheet` card: its fence, its parsing rules (the `document` card's), the preview, and Open's file. */
class SheetsCardTest {
    private fun body(fence: String) = fence.removePrefix("```spreadsheet\n").removeSuffix("\n```")

    @Test fun theFenceRoundTrips() {
        val card = SheetsCard.Card(
            "/var/senko/shared/Documents/Q3 \"Plan\".xlsx", "  Q3 Plan  ", 3, "Sales", "A1:D5",
            listOf(listOf("Month", "Sales"), listOf("Jan", "1\n2")),
        )
        val fence = SheetsCard.fence(card)
        assertEquals(
            "```spreadsheet\n{\"v\":1,\"path\":\"/var/senko/shared/Documents/Q3 \\\"Plan\\\".xlsx\",\"title\":\"Q3 Plan\",\"sheets\":3," +
                "\"sheet\":\"Sales\",\"range\":\"A1:D5\",\"preview\":[[\"Month\",\"Sales\"],[\"Jan\",\"1\\n2\"]]}\n```",
            fence,
        )
        val parsed = SheetsCard.parse(body(fence))!!
        assertEquals("Q3 Plan", parsed.title)
        assertEquals("Sales", parsed.sheet)
        assertEquals(3, parsed.sheets)
        assertEquals("A1:D5", parsed.range)
        assertEquals(listOf(listOf("Month", "Sales"), listOf("Jan", "1\n2")), parsed.preview)
    }

    @Test fun thePreviewIsCappedAtFiveByFour() {
        val rows = List(8) { r -> List(6) { c -> "r${r}c$c-" + "x".repeat(40) } }
        val parsed = SheetsCard.parse(body(SheetsCard.fence(SheetsCard.Card("/var/senko/shared/Documents/A.xlsx", "A", null, null, null, rows))))!!
        assertEquals(5, parsed.preview.size)
        assertTrue(parsed.preview.all { it.size == 4 })
        assertTrue(parsed.preview.flatten().all { it.codePointCount(0, it.length) == SheetsCard.MAX_CELL && it.endsWith("…") })
        assertEquals("1234", SheetsCard.cellText("1234"))
        // A body over 4 KiB drops the preview to fit.
        val wide = List(5) { List(4) { "\u0000".repeat(40) } }
        val dropped = SheetsCard.fence(SheetsCard.Card("/var/senko/shared/Documents/A.xlsx", "A", 2, null, null, wide))
        assertTrue(dropped.length < 4096 && !dropped.contains("preview"))
    }

    @Test fun badBodiesRenderAsCode() {
        val ok = """{"path":"/var/senko/shared/Documents/A.xlsx"}"""
        assertEquals("A", SheetsCard.parse(ok)!!.title)
        for (bad in listOf(
            """{"path":"/var/senko/workspace/A.xlsx"}""",
            """{"path":"/var/senko/shared/Documents/sub/A.xlsx"}""",
            """{"path":"/var/senko/shared/Documents/A.docx"}""",
            """{"path":"/var/senko/shared/Documents/.xlsx"}""",
            """{"path":"senko://shared/Documents/A.xlsx"}""",
            """{"v":2,"path":"/var/senko/shared/Documents/A.xlsx"}""",
            """{"v":"1","path":"/var/senko/shared/Documents/A.xlsx"}""",
            """{"path":"/var/senko/shared/Documents/A.xlsx"} trailing""",
            """[1]""",
            "{\"path\":\"/var/senko/shared/Documents/A.xlsx\",\"title\":\"" + "x".repeat(4100) + "\"}",
        )) assertNull(bad, SheetsCard.parse(bad))
        // Optional fields that break their rules are left out.
        val loose = SheetsCard.parse("""{"v":1.0,"path":"/var/senko/shared/Documents/B.CSV","sheets":-1,"range":"nope","sheet":"","rows":"x"}""")!!
        assertNull(loose.sheets)
        assertNull(loose.range)
        assertNull(loose.sheet)
        assertTrue(loose.preview.isEmpty())
        assertEquals("B", loose.title)
        // README: sheets 0 is allowed, a long sheet name is cut to 120, a non-string cell reads as empty, a non-array row invalidates.
        val zero = SheetsCard.parse("""{"path":"/var/senko/shared/Documents/B.xlsx","sheets":0,"sheet":"${"s".repeat(130)}","preview":[[1,"x"]]}""")!!
        assertEquals(0, zero.sheets)
        assertEquals(120, zero.sheet!!.length)
        assertEquals(listOf(listOf("", "x")), zero.preview)
        assertNull(SheetsCard.parse("""{"path":"/var/senko/shared/Documents/B.xlsx","preview":[["a"],"b"]}"""))
    }

    @Test fun cardsComeFromSummariesAndReads() {
        val summary = org.json.JSONObject("""{"sheetCount":2,"summary":"x","preview":{"sheet":1,"name":"Q3","range":"B2:C3","cells":[["Month","Sales"],["Jan",120]]}}""")
        val card = SheetsCard.fromSummary("/var/senko/shared/Documents/A.xlsx", "A", summary)
        assertEquals(2, card.sheets)
        assertEquals("Q3", card.sheet)
        assertEquals("B2:C3", card.range)
        assertEquals(listOf(listOf("Month", "Sales"), listOf("Jan", "120")), card.preview)
        // Nothing changed: no preview, the count from the session.
        val none = SheetsCard.fromSummary("/var/senko/shared/Documents/A.xlsx", "A", org.json.JSONObject("""{"changed":false}"""), sheets = 3)
        assertEquals(3, none.sheets)
        assertNull(none.sheet)
        assertTrue(none.preview.isEmpty())
        val read = SheetsCard.fromRead("/var/senko/shared/Documents/A.csv", "A", org.json.JSONObject("""{"name":"Data","range":"A1:B1","cells":[["1","2"]]}"""), 1)
        assertEquals("Data", read.sheet)
        assertEquals(listOf(listOf("1", "2")), read.preview)
    }

    @Test fun theCardIsRegisteredAndOpensOnlyDocumentsSpreadsheets() {
        assertTrue(SheetsCard.LANGUAGE in RichBlockRegistry.languages)
        val root = OfficeFixtures.temporaryDirectory()
        try {
            val docs = File(root, "Documents").apply { mkdirs() }
            File(docs, "A.xlsx").writeText("x")
            val card = SheetsCard.parse("""{"path":"/var/senko/shared/Documents/A.xlsx","sheet":"Q3"}""")!!
            assertNotNull(SpreadsheetBlockModel.file(docs, card))
            val gone = SheetsCard.parse("""{"path":"/var/senko/shared/Documents/Gone.xlsx"}""")!!
            assertNull(SpreadsheetBlockModel.file(docs, gone))
        } finally {
            root.deleteRecursively()
        }
    }
}
