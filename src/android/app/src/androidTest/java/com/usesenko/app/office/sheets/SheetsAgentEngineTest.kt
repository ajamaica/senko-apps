package com.usesenko.app.office.sheets

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeOpenDocuments
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.sheets.agent.SheetsAgent
import com.usesenko.app.office.sheets.agent.SheetsAgentCommand
import com.usesenko.app.office.sheets.agent.SheetsAgentEnvironment
import com.usesenko.app.office.sheets.agent.SheetsCard
import com.usesenko.app.office.sheets.core.SheetsEngine
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * `senko-sheets` against the real engine (`SS_AGENT`, prepare and commit): every action headless, the live editor
 * route through a real Sheets model (one "Senko Edit" step that Undo reverts), U-3's refusal and `--copy` on a viewer
 * file whose save drops content, and a stale revision. The files are read back by a fresh engine. emulator-5584 only.
 */
@RunWith(AndroidJUnit4::class)
class SheetsAgentEngineTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val documents = File(instrumentation.targetContext.cacheDir, "sheets-agent-${System.nanoTime()}").apply { mkdirs() }
    private val store = DocumentStore(documents)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var model: SheetsModel? = null

    @After fun tearDown() {
        model?.let { m ->
            instrumentation.runOnMainSync {
                OfficeOpenDocuments.unregisterSheetEditor(m)
                m.close()
            }
            runBlocking { SheetsSaves.await(m.file) }
        }
        scope.cancel()
        documents.deleteRecursively()
    }

    private val env = SheetsAgentEnvironment(
        documentsDir = documents,
        openEditor = { OfficeOpenDocuments.sheetEditor(it) },
        isOpen = { OfficeOpenDocuments.isSheetOpen(it) },
        openSession = { name, bytes -> EngineSession.open(name, bytes) },
        createSession = { EngineSession.create() },
    )

    private fun run(vararg args: String): SheetsAgentCommand.Output =
        runBlocking { withContext(Dispatchers.Main) { SheetsAgentCommand.run(args.toList(), env) } }

    private fun ok(vararg args: String): JSONObject {
        val out = run(*args)
        assertNull("${args.toList()}: ${out.message}", out.code)
        return out.data!!
    }

    /** What [cell] holds in [file] on disk, read by a fresh engine. */
    private fun stored(file: File, cell: String, sheet: Int = 0): String? = runBlocking {
        SheetsEngine.open(file.name, file.readBytes()).use { engine ->
            val out = engine.run(JSONObject().put("id", "cell.get").put("params", JSONObject().put("sheet", sheet).put("cell", cell)).toString(), engine.inspect().json().getLong("revision"))
            out.json().optJSONObject("result")?.let { r -> r.optString("input").takeIf { !r.isNull("input") } }
        }
    }

    private fun asset(path: String) = instrumentation.context.assets.open(path).use { it.readBytes() }

    private val sum = """[{"id":"cell.set","params":{"cell":"A1","input":"Month"}},{"id":"cell.set","params":{"cell":"B1","input":"Sales"}},""" +
        """{"id":"cell.set","params":{"cell":"A2","input":"Jan"}},{"id":"cell.set","params":{"cell":"B2","input":"120"}},""" +
        """{"id":"cell.set","params":{"cell":"B3","input":"=SUM(B2:B2)"}}]"""

    /** [xlsx] with one formula added to its first sheet's row 2 (`C2: =A2+1`), the rest of the package as it was. */
    private fun withFormula(xlsx: ByteArray): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        java.util.zip.ZipInputStream(xlsx.inputStream()).use { zin ->
            java.util.zip.ZipOutputStream(out).use { zout ->
                while (true) {
                    val entry = zin.nextEntry ?: break
                    var bytes = zin.readBytes()
                    if (entry.name == "xl/worksheets/sheet1.xml") {
                        val xml = bytes.decodeToString()
                        val at = xml.indexOf("</row>", xml.indexOf("<row r=\"2\""))
                        bytes = (xml.substring(0, at) + "<c r=\"C2\"><f>A2+1</f></c>" + xml.substring(at)).toByteArray()
                    }
                    zout.putNextEntry(java.util.zip.ZipEntry(entry.name))
                    zout.write(bytes)
                    zout.closeEntry()
                }
            }
        }
        return out.toByteArray()
    }

    private fun codes(warnings: org.json.JSONArray) = (0 until warnings.length()).map { warnings.getJSONObject(it).getString("code") }

    /**
     * R4f review, export warnings on the real engine. iOS's own check first: a CSV of a two-sheet workbook whose exported
     * sheet holds a formula lists the other sheets, then the formulas. Then a file whose open already warned (v01's date
     * filters, dropped, with a formula added): the open's warnings come first, then the save's, each once by code, as
     * `{code, summary}`.
     */
    @Test fun exportWarningsPutTheOpensFirstThenTheSaves() {
        ok("create", "Two", "--sheet-name", "Data", "--commands",
            """[{"id":"cell.set","params":{"cell":"A1","input":"=1+2","sheet":0}},{"id":"home.insertSheet","params":{}}]""")
        val two = ok("export", "Two", "--to", "csv", "--sheet", "Data").getJSONArray("warnings")
        assertEquals(listOf("csv_other_sheets", "csv_formulas_as_values"), codes(two))
        assertEquals(0, ok("export", "Two", "--to", "xlsx").getJSONArray("warnings").length())

        val file = File(documents, "Filters.xlsx").apply { writeBytes(withFormula(asset("sheets/viewer/v01-date-filter.xlsx"))) }
        val (open, saved) = runBlocking {
            SheetsEngine.open(file.name, file.readBytes()).use { e -> e.openSheetWarnings to e.save("csv").sheetWarnings }
        }
        val openCodes = open.filter { it.effect != com.usesenko.app.office.sheets.core.SheetWarning.Effect.KEPT }.map { it.code }.distinct()
        assertTrue("v01 drops something on open: $open", "date_filters" in openCodes)
        val warnings = ok("export", "Filters", "--to", "csv").getJSONArray("warnings")
        assertEquals("the open's first, then the save's", openCodes + "csv_formulas_as_values", codes(warnings))
        assertEquals(SheetsAgent.exportWarnings(saved).toString(), warnings.toString())
        for (i in 0 until warnings.length()) assertTrue(warnings.getJSONObject(i).getString("summary").isNotBlank())
    }

    @Test fun everyActionHeadless() {
        val created = ok("create", "Plan", "--sheet-name", "Q3", "--commands", sum)
        val file = File(documents, "Plan.xlsx")
        assertTrue(file.isFile)
        assertEquals("=SUM(B2:B2)", stored(file, "B3"))
        val card = SheetsCard.parse(created.getString("card").removePrefix("```spreadsheet\n").removeSuffix("\n```"))!!
        assertEquals("Q3", card.sheet)
        assertEquals(1, card.sheets)
        assertEquals("Month", card.preview.first().first())

        val outline = ok("outline", "Plan")
        assertTrue(outline.toString(), outline.toString().contains("Q3"))
        assertFalse("a headless outline says so", outline.getBoolean("open"))
        assertFalse("and carries no revision", outline.has("revision"))

        val read = ok("read", "Plan", "--range", "A1:B3", "--formulas")
        assertFalse(read.has("revision"))
        assertTrue(read.toString(), read.toString().contains("Month") && read.toString().contains("SUM"))

        val edited = ok("edit", "Plan", "--commands", """[{"id":"cell.set","params":{"sheet":"Q3","cell":"B2","input":"200"}}]""")
        assertTrue(edited.getString("summary"), edited.getString("summary").contains("B2"))
        assertEquals(1, edited.getJSONArray("results").length())
        assertFalse(edited.getBoolean("open"))
        assertFalse(edited.has("revision"))
        assertEquals("200", stored(file, "B2"))
        assertTrue(edited.getString("card").startsWith("```spreadsheet\n"))

        val csv = ok("export", "Plan", "--to", "csv", "--sheet", "Q3")
        assertTrue(File(documents, "Plan.csv").readText().contains("Month"))
        assertTrue(csv.has("card"))
        ok("export", "Plan", "--to", "xlsx", "--out", "Plan backup.xlsx")
        assertEquals("200", stored(File(documents, "Plan backup.xlsx"), "B2"))
        val pdf = run("export", "Plan", "--to", "pdf")
        if (pdf.code == null) assertTrue(File(documents, "Plan.pdf").readBytes().take(4).toByteArray().decodeToString() == "%PDF")
        else assertEquals(pdf.message, "engine", pdf.code)
    }

    @Test fun theEnginesAllowlistRefusesBlockedCommands() {
        ok("create", "Plan")
        val out = run("edit", "Plan", "--commands", """[{"id":"file.save","params":{"path":"/sdcard/x.xlsx"}}]""")
        assertTrue(out.code, out.code == "blocked" || out.code == "invalid")
        // The user's clipboard and history are refused.
        assertEquals("blocked", run("edit", "Plan", "--commands", """[{"id":"edit.undo","params":{}}]""").code)
        assertEquals("blocked", run("edit", "Plan", "--commands", """[{"id":"edit.copy","params":{"range":"A1"}}]""").code)
        // --revision is ignored for a file that isn't open.
        assertNull(run("edit", "Plan", "--commands", sum, "--revision", "99").code)
    }

    @Test fun u3RefusesAndCopyEditsACopy() {
        val file = File(documents, "Filters.xlsx").apply { writeBytes(asset("sheets/viewer/v01-date-filter.xlsx")) }
        val before = file.readBytes()
        val refused = run("edit", "Filters", "--commands", """[{"id":"cell.set","params":{"cell":"Z1","input":"x"}}]""")
        assertEquals("permission", refused.code)
        assertEquals(SheetsAgent.U3_CLOSED_MESSAGE, refused.message)
        assertTrue(before.contentEquals(file.readBytes()))
        val copy = ok("edit", "Filters", "--commands", """[{"id":"cell.set","params":{"cell":"Z1","input":"x"}}]""", "--copy")
        assertEquals("/var/senko/shared/Documents/Filters copy.xlsx", copy.getString("path"))
        assertEquals("x", stored(File(documents, "Filters copy.xlsx"), "Z1"))
        assertTrue(before.contentEquals(file.readBytes()))
    }

    @Test fun anOpenFileIsEditedLiveWithOneUndoStep() {
        ok("create", "Live", "--commands", sum)
        val file = File(documents, "Live.xlsx")
        val m = SheetsModel(file, store, scope, scope, localeJson = { "{}" })
        model = m
        instrumentation.runOnMainSync { OfficeOpenDocuments.registerSheetEditor(m) }
        runBlocking { withContext(Dispatchers.Main) { m.load() } }
        val outline = ok("outline", "Live")
        assertTrue(outline.getBoolean("open"))
        val revision = outline.getLong("revision")
        val edited = ok("edit", "Live", "--commands", """[{"id":"cell.set","params":{"cell":"B2","input":"999"}}]""", "--revision", "$revision")
        assertTrue(edited.getBoolean("open"))
        assertTrue(edited.getLong("revision") > revision)
        assertEquals("999", stored(file, "B2"))
        runBlocking { withContext(Dispatchers.Main) { assertNotNull(m.senkoEdit) } }
        // The old revision is stale now.
        assertEquals("stale", run("edit", "Live", "--commands", """[{"id":"cell.set","params":{"cell":"B2","input":"1"}}]""", "--revision", "$revision").code)
        // Undo is the editor's: one step back, then autosaved.
        instrumentation.runOnMainSync { m.undoSenkoEdit() }
        runBlocking { withContext(Dispatchers.Main) { assertTrue(m.flush()) } }
        assertEquals("120", stored(file, "B2"))
    }

    /** Opens [file] in a real Sheets model registered as its editor, edits B2 live, and returns the model. */
    private fun liveEdit(file: File, input: String): SheetsModel {
        val m = SheetsModel(file, store, scope, scope, localeJson = { "{}" })
        model = m
        instrumentation.runOnMainSync { OfficeOpenDocuments.registerSheetEditor(m) }
        runBlocking { withContext(Dispatchers.Main) { m.load() } }
        val edited = ok("edit", file.name, "--commands", """[{"id":"cell.set","params":{"cell":"B2","input":"$input"}}]""")
        assertTrue(edited.getString("summary"), edited.getString("summary").contains("B2"))
        assertEquals(1, edited.getJSONArray("results").length())
        return m
    }

    /** Ruling 1: an open `.csv` is written as CSV while the edit is pending (SS_SAVE_AS csv), never as the prepared `.xlsx`. */
    @Test fun anOpenCsvIsWrittenAsCsv() {
        val file = File(documents, "Data.csv").apply { writeText("Month,Sales\nJan,120\n") }
        liveEdit(file, "999")
        val text = file.readText()
        assertTrue(text, text.startsWith("Month,Sales") && text.contains("999"))
        assertFalse("not a zip", file.readBytes().take(2).toByteArray().decodeToString() == "PK")
    }

    /** Ruling 1: an open `.xlsm` keeps its macros: written as `.xlsm` while the edit is pending. */
    @Test fun anOpenXlsmKeepsItsMacros() {
        val file = File(documents, "Macros.xlsm").apply { writeBytes(asset("sheets/files/f05-macro.xlsm")) }
        liveEdit(file, "999")
        assertEquals("999", stored(file, "B2"))
        val reopened = runBlocking { SheetsEngine.open(file.name, file.readBytes()).use { it.openSheetWarnings.map { w -> w.code } } }
        assertTrue("the macros are still there: $reopened", "macros_kept" in reopened)
    }
}
