package com.usesenko.app.office.sheets.agent

import com.usesenko.app.office.core.DocsFolder
import com.usesenko.app.office.core.PathFolder
import com.usesenko.app.office.sheets.FakeSheetsSession
import com.usesenko.app.office.sheets.SheetsSession
import com.usesenko.app.office.sheets.ask.SheetsDocumentId
import com.usesenko.app.office.sheets.ask.SheetsEditorHostTest
import com.usesenko.app.office.sheets.core.SheetWarning
import kotlinx.coroutines.test.runTest
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/**
 * `senko-sheets` against src/shared/sheets/agent.md: `--help` byte for byte, the host messages, the order of checks,
 * paths and links, routing (an open editor or a headless session) with `open` and `revision`, U-3 and `--copy`, the batch
 * spliced as given, create, export and the envelope. The engine is [FakeSheetsSession]; the engine-backed cases are
 * SheetsAgentEngineTest (instrumented).
 */
class SheetsAgentCommandTest {
    @get:Rule val temp = TemporaryFolder()
    private lateinit var documents: File

    /** The sessions the command opened headless, by file name. */
    private val opened = mutableListOf<Pair<String, FakeSheetsSession>>()
    private val created = mutableListOf<FakeSheetsSession>()
    private var prepare: (String, FakeSheetsSession) -> Unit = { _, _ -> }
    private var editors = mutableMapOf<String, SheetsAgentEditor>()
    private var folder: (File) -> DocsFolder? = { PathFolder.open(it) }

    private val openedInUi = mutableListOf<File>()
    private var claimed = emptySet<String>()

    @Before fun setUp() {
        documents = temp.newFolder("Documents")
    }

    private fun env() = SheetsAgentEnvironment(
        documentsDir = documents,
        openEditor = { f -> editors[f.name] },
        isOpen = { f -> f.name in editors || f.name in claimed },
        openSession = { name, bytes ->
            FakeSheetsSession().also { s ->
                if (bytes.decodeToString().startsWith("{")) s.cells.putAll(parseCells(bytes.decodeToString()))
                prepare(name, s)
                opened += name to s
            }
        },
        createSession = { FakeSheetsSession().also { created += it } },
        readInput = { path -> if (path == "/var/senko/workspace/batch.json") SET_A1 else null },
        openDocuments = { folder(documents) },
        showInEditor = { file -> openedInUi += file; com.usesenko.app.office.core.DocsShowResult.SHOWN },
    )

    /** The fake's save bytes are its cell map (`{A1=42}`); a session opened from them starts with those cells. */
    private fun parseCells(text: String): Map<String, String> = text.trim('{', '}').split(", ").filter { it.contains('=') }
        .associate { it.substringBefore('=') to it.substringAfter('=') }

    private suspend fun run(vararg args: String) = SheetsAgentCommand.run(args.toList(), env())

    private fun put(name: String, text: String = "original") = File(documents, name).apply { writeText(text) }

    /** A file open in a (fake) editor: its own session, revision 7. */
    private inner class FakeEditor(override val file: File) : SheetsAgentEditor {
        val session = FakeSheetsSession().apply { revision = 7 }
        val calls = mutableListOf<String>()
        override suspend fun <T> agentSession(block: suspend (SheetsSession) -> T): T? = block(session)
        override suspend fun agentEdit(batch: String, expected: Long?): SheetsAgentEdits.Outcome {
            calls += "edit:${expected ?: "-"}"
            return SheetsAgentEdits.live(session, session.revision, batch, "xlsx", file.name, keep = { null }) { calls += "write" }
        }
    }

    // --help

    /** agent.md's `text` block, extracted at test time (never a pasted copy), each line ending in a line feed. */
    @Test fun helpIsAgentMdsBlockByteForByte() = runTest {
        val md = listOf(File("../../shared/sheets/agent.md"), File("../../../shared/sheets/agent.md")).first { it.isFile }.readText()
        val start = md.indexOf("```text\n") + "```text\n".length
        val block = md.substring(start, md.indexOf("\n```", start))
        assertEquals(block, SheetsAgentCommand.HELP)
        for (args in listOf(listOf("--help"), listOf("-h"), listOf("edit", "--help"), emptyList())) {
            val out = SheetsAgentCommand.run(args, env())
            assertEquals("help", out.action)
            assertEquals(0, out.exit)
            assertEquals(block, out.message)
        }
    }

    // Host messages

    @Test fun argumentMessagesAreAgentMds() = runTest {
        put("Budget.xlsx")
        assertEquals("Unknown command 'delete'. Valid commands: list, outline, read, edit, create, export, open. Use --help for details.", run("delete", "B").message)
        assertEquals(2, run("delete", "B").exit)
        assertEquals("Unknown option '--x' for edit. Use --help for details.", run("edit", "Budget", "--x").message)
        assertEquals("--range needs a value.", run("read", "Budget", "--range").message)
        assertEquals("--sheet is given more than once.", run("read", "Budget", "--sheet", "A", "--sheet", "B").message)
        assertEquals("edit needs a spreadsheet path. Use --help for details.", run("edit", "--commands", SET_A1).message)
        assertEquals("Unexpected argument 'X'. Use --help for details.", run("outline", "Budget", "X").message)
        assertEquals("edit needs --commands '<json>' or --commands-file <path>.", run("edit", "Budget").message)
        assertEquals("Use --commands or --commands-file, not both.", run("edit", "Budget", "--commands", SET_A1, "--commands-file", "/x").message)
        assertEquals("The batch must be a JSON array of {\"id\", \"params\"} commands.", run("edit", "Budget", "--commands", "nope").message)
        assertEquals("The batch must be a JSON array of {\"id\", \"params\"} commands.", run("edit", "Budget", "--commands", "[1]").message)
        assertEquals("Couldn't read '/var/senko/workspace/missing.json': give a UTF-8 file of at most 1 MiB.",
            run("edit", "Budget", "--commands-file", "/var/senko/workspace/missing.json").message)
        assertEquals("--revision must be a whole number.", run("edit", "Budget", "--commands", SET_A1, "--revision", "x").message)
        assertEquals("export needs --to xlsx, --to csv or --to pdf.", run("export", "Budget").message)
        assertEquals("export needs --to xlsx, --to csv or --to pdf.", run("export", "Budget", "--to", "docx").message)
        assertEquals("--sheet works only with --to csv.", run("export", "Budget", "--to", "xlsx", "--sheet", "A").message)
        assertEquals("--sheet works only with --to csv.", run("export", "Budget", "--to", "pdf", "--sheet", "A").message)
        assertEquals("--out must end in .csv, or have no extension.", run("export", "Budget", "--to", "csv", "--out", "x.pdf").message)
        val big = run("edit", "Budget", "--commands", "[" + " ".repeat(1 shl 20) + "]")
        assertEquals("limit", big.code)
        assertEquals("The batch is larger than 1 MiB.", big.message)
    }

    @Test fun pathMessagesAreAgentMds() = runTest {
        assertEquals("'/var/senko/workspace/x.xlsx' is not a spreadsheet directly in /var/senko/shared/Documents.", run("outline", "/var/senko/workspace/x.xlsx").message)
        assertEquals("'/var/senko/shared/Documents/sub/x.xlsx' is not a spreadsheet directly in /var/senko/shared/Documents.",
            run("outline", "/var/senko/shared/Documents/sub/x.xlsx").message)
        assertEquals("'Report.docx' isn't a spreadsheet Senko opens (.xlsx, .xlsm, .xls, .csv or .tsv).", run("outline", "Report.docx").message)
        val missing = run("outline", "Nope")
        assertEquals("not_found", missing.code)
        assertEquals("No spreadsheet 'Nope.xlsx' in /var/senko/shared/Documents.", missing.message)
        assertEquals("create makes .xlsx files; 'Plan.csv' has another extension.", run("create", "Plan.csv").message)
        put("Plan.xlsx")
        assertEquals("'Plan.xlsx' already exists. Pass --replace to overwrite it, or pick another name.", run("create", "plan").message)
    }

    /** agent.md "Order of checks": the arguments, then the path, before the permission (the handler asks after [precheck]). */
    @Test fun argumentsAndPathAreCheckedBeforeThePermission() {
        assertEquals("invalid", SheetsAgentCommand.precheck(listOf("edit", "Nope"), env())!!.code)
        assertEquals("not_found", SheetsAgentCommand.precheck(listOf("edit", "Nope", "--commands", SET_A1), env())!!.code)
        put("Budget.xlsx")
        assertEquals("a malformed batch is an argument", "invalid", SheetsAgentCommand.precheck(listOf("edit", "Nope", "--commands", "[bad"), env())!!.code)
        assertNull(SheetsAgentCommand.precheck(listOf("edit", "Budget", "--commands", SET_A1), env()))
        assertNull(SheetsAgentCommand.precheck(listOf("create", "New", "--commands", SET_A1), env()))
        assertTrue(SheetsAgentCommand.isWrite(listOf("--compact", "create", "x")))
        assertFalse(SheetsAgentCommand.isWrite(listOf("list")))
        assertFalse(SheetsAgentCommand.isWrite(listOf("read", "x")))
        assertFalse(SheetsAgentCommand.isWrite(listOf("open", "x")))
        assertFalse(SheetsAgentCommand.isWrite(listOf("edit", "--help")))
    }

    @Test fun permissionAndEngineMessages() {
        assertEquals(
            "Permission denied: the user didn't allow senko-sheets to change spreadsheets. Nothing was written. To change permissions: [Open Permissions](senko://settings/permissions)",
            SheetsAgent.DENIED_MESSAGE,
        )
        assertEquals(
            "Permission denied: the request for 'senko-sheets' timed out. Nothing was written. To change permissions: [Open Permissions](senko://settings/permissions)",
            SheetsAgent.TIMED_OUT_MESSAGE,
        )
        val closed = SheetsAgentFailure.of(com.usesenko.app.office.sheets.core.SheetsEngine.BridgeException(2, "", "closed"))
        assertEquals("engine", closed.code)
        assertEquals("The spreadsheet closed while Senko was using it. Try again.", closed.message)
        assertEquals("engine", SheetsAgentFailure.of(com.usesenko.app.office.sheets.core.SheetsEngine.BridgeException(5, "unreadable", "x")).code)
        assertEquals("stale", SheetsAgentFailure.of(com.usesenko.app.office.sheets.core.SheetsEngine.BridgeException(3, "stale", "x")).code)
    }

    /** Final review M1: a bad --out and an existing create name are refused before the permission is asked. */
    @Test fun outAndExistingNamesAreArguments() {
        put("Budget.xlsx")
        assertEquals("--out must end in .csv, or have no extension.",
            SheetsAgentCommand.precheck(listOf("export", "Budget", "--to", "csv", "--out", "x.pdf"), env())!!.message)
        assertEquals("invalid", SheetsAgentCommand.precheck(listOf("export", "Budget", "--to", "csv", "--out", "/var/senko/workspace/x"), env())!!.code)
        assertEquals("'Budget.xlsx' already exists. Pass --replace to overwrite it, or pick another name.",
            SheetsAgentCommand.precheck(listOf("create", "budget"), env())!!.message)
        assertNull(SheetsAgentCommand.precheck(listOf("create", "Budget", "--replace"), env()))
    }

    /** Final review M3: a screen showing the file without a workbook to share refuses every action, as iOS. */
    @Test fun aClaimedFileWithoutAnEditorRefuses() = runTest {
        put("Busy.xlsx")
        claimed = setOf("Busy.xlsx")
        for (args in listOf(listOf("outline", "Busy"), listOf("edit", "Busy", "--commands", SET_A1), listOf("export", "Busy", "--to", "csv"),
            listOf("edit", "Busy", "--commands", SET_A1, "--copy"))) {
            val out = SheetsAgentCommand.run(args, env())
            assertEquals(args.toString(), "engine", out.code)
            assertEquals("The spreadsheet closed while Senko was using it. Try again.", out.message)
        }
        assertTrue("never headless", opened.isEmpty())
    }

    /** Ruling: create --replace of a file whose save would remove content is refused like edit. */
    @Test fun createReplaceRespectsU3() = runTest {
        put("Pivot.xlsx")
        prepare = { _, s -> s.openWarnings = listOf(DROPPED) }
        val out = run("create", "Pivot", "--replace")
        assertEquals("permission", out.code)
        assertEquals(SheetsAgent.U3_CLOSED_MESSAGE, out.message)
        assertEquals("original", File(documents, "Pivot.xlsx").readText())
        assertTrue(created.isEmpty())
    }

    @Test fun summariesAreEmptyTextWithoutABatch() = runTest {
        assertEquals("", run("create", "Blank").data!!.getString("summary"))
    }

    /** Final review M13: a failed locale fails the call (a read in the wrong locale would mislead). */
    @Test fun aFailedLocaleFails() = runTest {
        put("Budget.xlsx")
        prepare = { _, s -> s.failLocale = true }
        assertEquals("bad locale", run("outline", "Budget").message)
        assertEquals("engine", run("outline", "Budget").code)
    }

    // Paths and links

    @Test fun namesAndLinks() {
        assertEquals("Budget.xlsx", SheetsAgentCommand.fileName("Budget"))
        assertEquals("Data.csv", SheetsAgentCommand.fileName("Data.csv"))
        assertEquals("Macros.XLSM", SheetsAgentCommand.fileName("Macros.XLSM"))
        assertEquals("Q3 Plan.xlsx", SheetsAgentCommand.fileName("/var/senko/shared/Documents/Q3 Plan.xlsx"))
        assertEquals("Q3 Plan.xlsx", SheetsAgentCommand.fileName("senko://shared/Documents/Q3%20Plan.xlsx"))
        assertNull(SheetsAgentCommand.fileName("/var/senko/shared/Documents/Report.docx"))
        assertNull(SheetsAgentCommand.fileName("../x.xlsx"))
        assertNull(SheetsAgentCommand.fileName(".hidden.xlsx"))
        assertEquals("senko://shared/Documents/Q3%20Report%20%C3%A9.xlsx", SheetsAgentCommand.link(File(documents, "Q3 Report é.xlsx")))
    }

    // Reads

    @Test fun headlessReadsSayNotOpenAndCarryNoRevision() = runTest {
        put("Budget.xlsx")
        val outline = run("outline", "Budget").data!!
        assertEquals("/var/senko/shared/Documents/Budget.xlsx", outline.getString("path"))
        assertEquals("senko://shared/Documents/Budget.xlsx", outline.getString("link"))
        assertFalse(outline.getBoolean("open"))
        assertFalse(outline.has("revision"))
        assertFalse("open is left out of a headless request", opened.single().second.agentRequests.single().has("open"))
        assertTrue(opened.single().second.closed)
        val read = run("read", "Budget", "--sheet", "Q3", "--range", "A1:H50", "--formulas").data!!
        val request = opened.last().second.agentRequests.single()
        assertEquals("Q3", request.getString("sheet"))
        assertEquals("A1:H50", request.getString("range"))
        assertTrue(request.getBoolean("formulas"))
        assertFalse(read.has("revision"))
        assertTrue(read.getString("markdown").startsWith("|"))
    }

    @Test fun anOpenFileIsReadThroughItsEditorWithItsRevision() = runTest {
        val editor = FakeEditor(put("Live.xlsx"))
        editors["Live.xlsx"] = editor
        val data = run("outline", "Live").data!!
        assertTrue(data.getBoolean("open"))
        assertEquals(7, data.getInt("revision"))
        assertTrue(editor.session.agentRequests.single().getBoolean("open"))
        assertTrue("never headless", opened.isEmpty())
    }

    // Edits

    @Test fun headlessEditSplicesTheBatchAsGiven() = runTest {
        val file = put("Budget.xlsx")
        val batch = """[ {"params":{"input":"42","cell":"A1"},"id":"cell.set"} ]"""
        val out = run("edit", "Budget", "--commands", batch, "--revision", "99")
        assertNull(out.message, out.code)
        val session = opened.single().second
        assertEquals("""{"op":"check_edit","commands":$batch}""", session.agentTexts.first())
        assertEquals("--revision is ignored for a file that isn't open", listOf("edit@1"), session.edits)
        assertEquals("{A1=42}", file.readText())
        val data = out.data!!
        assertFalse(data.getBoolean("open"))
        assertFalse(data.has("revision"))
        assertEquals(1, data.getJSONArray("results").length())
        assertEquals("'Sheet1': A1 (1 cells).", data.getString("summary"))
        assertEquals("senko://shared/Documents/Budget.xlsx", data.getString("link"))
        val card = SheetsCard.parse(data.getString("card").removePrefix("```spreadsheet\n").removeSuffix("\n```"))!!
        assertEquals(listOf(listOf("42")), card.preview)
        assertTrue(session.closed)
    }

    /**
     * Final review I6: an edit of a closed spreadsheet replaces the file atomically, which drops its extended attributes;
     * its Ask Senko id and inode stamp go back on it, so the spreadsheet's chat still finds it (iOS: SheetsDocumentID.write).
     */
    @Test fun aClosedFileEditKeepsItsAskSenkoId() = runTest {
        SheetsDocumentId.attributes = SheetsEditorHostTest.NioAttributes
        try {
            val file = put("Budget.xlsx")
            val id = SheetsDocumentId.id(file)
            val inodeBefore = SheetsEditorHostTest.NioAttributes.inode(file)
            assertNull(run("edit", "Budget", "--commands", SET_A1).code)
            assertEquals("{A1=42}", file.readText())
            assertTrue("the replace made a new file", inodeBefore == null || inodeBefore != SheetsEditorHostTest.NioAttributes.inode(file))
            assertEquals("the id is back on the file", id, SheetsDocumentId.stored(file))
            assertEquals("stamped with the new file's inode", SheetsEditorHostTest.NioAttributes.inode(file)?.toString(),
                SheetsEditorHostTest.NioAttributes.read(file, SheetsDocumentId.INODE_ATTRIBUTE))
            assertEquals("the chat finds its spreadsheet", file, SheetsDocumentId.fileFor(id, documents))
        } finally {
            SheetsDocumentId.attributes = SheetsDocumentId.OsAttributes
        }
    }

    /** Final review I6: the id is never read or written through a link: the link's target keeps its own id and bytes. */
    @Test fun aLinkedFilesIdIsNeverTouched() = runTest {
        SheetsDocumentId.attributes = SheetsEditorHostTest.NioAttributes
        try {
            val real = File(temp.newFolder("Elsewhere"), "Real.xlsx").apply { writeText("original") }
            val id = SheetsDocumentId.id(real)
            java.nio.file.Files.createSymbolicLink(File(documents, "Link.xlsx").toPath(), real.toPath())
            run("edit", "Link", "--commands", SET_A1)
            assertEquals("the link's target keeps its own id", id, SheetsDocumentId.stored(real))
            assertEquals("original", real.readText())
        } finally {
            SheetsDocumentId.attributes = SheetsDocumentId.OsAttributes
        }
    }

    @Test fun commandsFileAndCsv() = runTest {
        val file = put("Budget.xlsx")
        assertNull(run("edit", "Budget", "--commands-file", "/var/senko/workspace/batch.json").code)
        assertEquals("{A1=42}", file.readText())
        val csv = put("Data.csv")
        assertNull(run("edit", "Data.csv", "--commands", SET_A1).code)
        assertEquals(listOf("csv"), opened.last().second.formats)
        assertEquals("{A1=42}", csv.readText())
    }

    /** R5 ruling: the agent takes `.tsv` with CSV's one-sheet rules: read and edited, saved back as TSV. */
    @Test fun aTsvIsEditedAsTsv() = runTest {
        val tsv = put("Trips.tsv")
        assertNotNull(run("outline", "Trips.tsv").data)
        assertNull(run("edit", "Trips.tsv", "--commands", SET_A1).code)
        assertEquals(listOf("tsv"), opened.last().second.formats)
        assertEquals("{A1=42}", tsv.readText())
    }

    /** The text agent.md's host-message table gives for an `edit` of an `.xls` without `--copy` (its last cell, in backticks). */
    private fun agentMdXlsMessage(): String {
        val md = listOf(File("../../shared/sheets/agent.md"), File("../../../shared/sheets/agent.md")).first { it.isFile }
        val row = md.readLines().first { it.startsWith("| `permission` | `edit` of an `.xls` without `--copy` |") }
        return row.substringAfterLast("| `").removeSuffix("` |")
    }

    /** R5 wave 2: an .xls is read, but edited only with --copy (saved as .xlsx); the .xls is never written. */
    @Test fun anXlsIsEditedOnlyAsACopy() = runTest {
        val xls = put("Old.xls")
        assertNotNull(run("outline", "Old.xls").data)
        val refused = run("edit", "Old.xls", "--commands", SET_A1)
        assertEquals("agent.md: permission", "permission", refused.code)
        assertEquals(agentMdXlsMessage(), refused.message)
        assertEquals("original", xls.readText())
        assertNull(run("edit", "Old.xls", "--copy", "--commands", SET_A1).code)
        assertEquals("original", xls.readText())
        assertTrue("the copy is an .xlsx", File(documents, "Old copy.xlsx").isFile)
    }

    @Test fun refusalsChangeNothing() = runTest {
        val file = put("Budget.xlsx")
        val blocked = run("edit", "Budget", "--commands", """[{"id":"file.save","params":{"path":"/tmp/x"}}]""")
        assertEquals("blocked", blocked.code)
        assertTrue(opened.single().second.edits.isEmpty())
        val failing = run("edit", "Budget", "--commands", """[{"id":"cell.set","params":{"cell":"A1","input":"1"}},{"id":"engine.fail","params":{}}]""")
        assertEquals("engine", failing.code)
        assertEquals("original", file.readText())
    }

    @Test fun aFailedWriteSaysSo() = runTest {
        val file = put("Budget.xlsx")
        folder = { dir -> FailingFolder(PathFolder.open(dir)!!) }
        val out = run("edit", "Budget", "--commands", SET_A1)
        assertEquals("engine", out.code)
        assertEquals("Couldn't write 'Budget.xlsx'. Nothing was changed.", out.message)
        assertEquals("original", file.readText())
    }

    @Test fun u3RefusesAClosedFileUnlessCopy() = runTest {
        val file = put("Pivot.xlsx")
        prepare = { _, s -> s.openWarnings = listOf(DROPPED) }
        val refused = run("edit", "Pivot", "--commands", SET_A1)
        assertEquals("permission", refused.code)
        assertEquals(
            "This file has content saving would remove. Edit a copy with --copy, or ask the user to open it in Sheets and choose Keep Editing.",
            refused.message,
        )
        assertEquals("original", file.readText())
        val copy = run("edit", "Pivot", "--commands", SET_A1, "--copy").data!!
        assertEquals("/var/senko/shared/Documents/Pivot copy.xlsx", copy.getString("path"))
        assertEquals("senko://shared/Documents/Pivot%20copy.xlsx", copy.getString("link"))
        assertTrue(copy.getBoolean("copy"))
        assertFalse(copy.getBoolean("open"))
        assertFalse(copy.has("revision"))
        assertEquals("{A1=42}", File(documents, "Pivot copy.xlsx").readText())
        assertEquals("original", file.readText())
        run("edit", "Pivot", "--commands", SET_A1, "--copy")
        assertTrue(File(documents, "Pivot copy 2.xlsx").isFile)
    }

    @Test fun aMacroCopyIsXlsm() = runTest {
        put("Book.xlsx")
        prepare = { _, s -> if (s.openWarnings.isEmpty()) s.openWarnings = listOf(SheetWarning("macros_kept", "kept", SheetWarning.Effect.KEPT, null, "Macros")) }
        val out = run("edit", "Book", "--commands", SET_A1, "--copy")
        assertEquals("/var/senko/shared/Documents/Book copy.xlsm", out.data!!.getString("path"))
    }

    @Test fun anOpenFileIsEditedThroughItsEditor() = runTest {
        val file = put("Live.xlsx")
        val editor = FakeEditor(file)
        editors["Live.xlsx"] = editor
        val out = run("edit", "Live", "--commands", SET_A1, "--revision", "7")
        assertNull(out.message, out.code)
        assertEquals(listOf("edit:7", "write"), editor.calls)
        assertTrue(out.data!!.getBoolean("open"))
        assertEquals(8, out.data!!.getInt("revision"))
        assertTrue("never headless", opened.isEmpty())
    }

    /** `--copy` of an open file: the editor session's state, saved in the copy's format; the editor is never touched. */
    @Test fun aCopyOfAnOpenFileComesFromTheEditorSession() = runTest {
        val file = put("Live.xlsx")
        val editor = FakeEditor(file)
        editor.session.cells["B1"] = "unsaved"
        editors["Live.xlsx"] = editor
        val out = run("edit", "Live", "--commands", SET_A1, "--copy").data!!
        assertTrue(out.getBoolean("copy"))
        assertEquals(listOf("xlsx"), editor.session.formats)
        assertTrue("no prepare, no commit on the editor", editor.session.edits.isEmpty() && editor.calls.isEmpty())
        val copy = File(documents, "Live copy.xlsx").readText()
        assertTrue(copy, copy.contains("A1=42") && copy.contains("B1=unsaved"))
        assertEquals("original", file.readText())
    }

    @Test fun anEditorsRefusalIsPassedOn() = runTest {
        val file = put("Live.xlsx")
        editors["Live.xlsx"] = object : SheetsAgentEditor {
            override val file = file
            override suspend fun <T> agentSession(block: suspend (SheetsSession) -> T): T? = null
            override suspend fun agentEdit(batch: String, expected: Long?): SheetsAgentEdits.Outcome =
                throw SheetsAgentFailure("permission", SheetsAgent.U3_MESSAGE)
        }
        val out = run("edit", "Live", "--commands", SET_A1)
        assertEquals("permission", out.code)
        assertEquals(SheetsAgent.U3_MESSAGE, out.message)
    }

    // Create

    @Test fun createMakesANewWorkbook() = runTest {
        val out = run("create", "Plan", "--sheet-name", "Q3", "--commands", SET_A1)
        assertNull(out.message, out.code)
        val session = created.single()
        assertEquals(
            "the rename is spliced before the batch",
            """{"op":"check_edit","commands":[{"id":"sheet.rename","params":{"sheet":0,"name":"Q3"}},{"id":"cell.set","params":{"cell":"A1","input":"42"}}]}""",
            session.agentTexts.first(),
        )
        assertEquals(listOf("Q3"), session.sheetNames)
        val data = out.data!!
        assertFalse(data.has("open"))
        assertFalse(data.has("revision"))
        assertTrue(File(documents, "Plan.xlsx").readText().contains("A1=42"))
        assertTrue(data.getString("card").startsWith("```spreadsheet\n{\"v\":1,\"path\":\"/var/senko/shared/Documents/Plan.xlsx\""))
        assertTrue(session.closed)
    }

    @Test fun createReplaces() = runTest {
        put("Plan.xlsx")
        assertNotNull(run("create", "Plan", "--replace").data)
        assertTrue(File(documents, "Plan.xlsx").readText() != "original")
        editors["Plan.xlsx"] = FakeEditor(File(documents, "Plan.xlsx"))
        val open = run("create", "Plan", "--replace")
        assertEquals("permission", open.code)
        assertEquals("'Plan.xlsx' is open in Sheets. Ask the user to close it first.", open.message)
    }

    // Export

    @Test fun exportNamesTheCopy() = runTest {
        put("Budget.xlsx")
        prepare = { _, s -> s.sheetNames = listOf("Sheet1", "Q3") }
        val csv = run("export", "Budget", "--to", "csv", "--sheet", "Q3").data!!
        assertEquals("Q3", opened.first().second.sent("sheet.activate").single().getString("sheet"))
        assertEquals("/var/senko/shared/Documents/Budget.csv", csv.getString("out"))
        assertEquals("senko://shared/Documents/Budget.csv", csv.getString("link"))
        assertTrue(csv.has("card"))
        assertEquals("/var/senko/shared/Documents/Budget 2.csv", run("export", "Budget", "--to", "csv").data!!.getString("out"))
        assertEquals("/var/senko/shared/Documents/Report.pdf", run("export", "Budget", "--to", "pdf", "--out", "Report").data!!.getString("out"))
        assertEquals("/var/senko/shared/Documents/Report 2.pdf", run("export", "Budget", "--to", "pdf", "--out", "Report.PDF").data!!.getString("out"))
        assertEquals("/var/senko/shared/Documents/budget 2.xlsx", run("export", "Budget", "--to", "xlsx", "--out", "budget.xlsx").data!!.getString("out"))
        assertEquals("original", File(documents, "Budget.xlsx").readText())
    }

    /** An open file exports its editor session's current state; a CSV of another sheet goes through a headless copy. */
    @Test fun exportOfAnOpenFileUsesTheEditorSession() = runTest {
        prepare = { _, s -> s.sheetNames = listOf("Sheet1", "Q3") }
        val editor = FakeEditor(put("Live.xlsx"))
        editor.session.cells["A1"] = "unsaved"
        editor.session.sheetNames = listOf("Sheet1", "Q3")
        editors["Live.xlsx"] = editor
        assertNotNull(run("export", "Live", "--to", "csv").data)
        assertEquals(listOf("csv"), editor.session.formats)
        assertEquals("{A1=unsaved}", File(documents, "Live.csv").readText())
        assertNotNull(run("export", "Live", "--to", "csv", "--sheet", "Q3").data)
        assertTrue("the editor's active sheet never moves", editor.session.sent("sheet.activate").isEmpty())
        assertEquals("xlsx", editor.session.formats.last())
    }

    /**
     * R4f, agent.md "export": `warnings` is the save's `dropped` and `changed` warnings, never `kept`, once per code in the
     * save's order, as `{code, summary}` (the message for a missing or blank summary); `[]` when there is none.
     */
    @Test fun exportWarningsAreTheSavesDroppedAndChangedOncePerCode() = runTest {
        put("Budget.xlsx")
        prepare = { _, s ->
            s.openWarnings = listOf(SheetWarning("slicers", "Slicers are dropped", SheetWarning.Effect.DROPPED, null, "Slicers"))
            s.saveWarnings = listOf(
                SheetWarning("slicers", "Slicers are dropped", SheetWarning.Effect.DROPPED, null, "Slicers"),
                SheetWarning("macros_kept", "kept", SheetWarning.Effect.KEPT, null, "Macros"),
                SheetWarning("sheet_damaged", "sheet A is damaged", SheetWarning.Effect.DROPPED, "A", "Damaged rows"),
                SheetWarning("sheet_damaged", "sheet B is damaged", SheetWarning.Effect.DROPPED, "B", "Damaged rows"),
                SheetWarning("data_tables", "what-if data tables are not supported", SheetWarning.Effect.CHANGED, null, " "),
                SheetWarning("csv_other_sheets", "other sheets", SheetWarning.Effect.DROPPED, "Sheet2", "Other sheets"),
                SheetWarning("slicers", "Slicers are dropped", SheetWarning.Effect.DROPPED, null, "Slicers"),
            )
        }
        val warnings = run("export", "Budget", "--to", "csv").data!!.getJSONArray("warnings")
        val pairs = List(warnings.length()) { warnings.getJSONObject(it).let { w -> w.getString("code") to w.getString("summary") } }
        assertEquals(
            listOf(
                "slicers" to "Slicers",
                "sheet_damaged" to "Damaged rows",
                "data_tables" to "what-if data tables are not supported",
                "csv_other_sheets" to "Other sheets",
            ),
            pairs,
        )
        assertEquals("each is {code, summary} and nothing else", 2, warnings.getJSONObject(0).length())
        prepare = { _, _ -> }
        assertEquals("always there, [] when there is none", 0, run("export", "Budget", "--to", "pdf").data!!.getJSONArray("warnings").length())
    }

    @Test fun anUnsupportedPdfIsEngine() = runTest {
        put("Budget.xlsx")
        prepare = { _, s -> s.failSave = true }
        assertEquals("engine", run("export", "Budget", "--to", "pdf").code)
    }

    @Test fun listAndOpenWork() = runTest {
        put("Budget.xlsx")
        put("notes.csv")
        put("Report.docx")
        val list = run("list")
        assertEquals(0, list.exit)
        assertEquals("list", list.action)
        val files = list.data!!.getJSONArray("spreadsheets")
        assertEquals(2, files.length())
        assertEquals("Budget.xlsx", files.getJSONObject(0).getString("name"))
        assertFalse(files.getJSONObject(0).getBoolean("open"))
        assertEquals("notes.csv", files.getJSONObject(1).getString("name"))

        val opened = run("open", "Budget")
        assertEquals(0, opened.exit)
        assertEquals("open", opened.action)
        assertEquals("/var/senko/shared/Documents/Budget.xlsx", opened.data!!.getString("path"))
        assertTrue(opened.data!!.getBoolean("opened"))
        assertEquals(listOf("Budget.xlsx"), openedInUi.map { it.name })
    }

    // The envelope

    @Test fun theEnvelope() = runTest {
        val out = run("outline", "Nope")
        val envelope = out.envelope()
        assertFalse(envelope.getBoolean("ok"))
        assertEquals("senko-sheets", envelope.getString("tool"))
        assertEquals("not_found", envelope.getJSONObject("error").getString("code"))
        assertEquals(1, out.exit)
        assertTrue(envelope.getString("timestamp").matches(Regex("""\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d.+""")))
    }

    @Test fun summariesReadAsLines() {
        val summary = JSONObject("""{"changed":true,"summary":"x","sheets":[{"name":"Q3","change":"edited","ranges":["B2:C4","D5"],"also":["column widths"]},""" +
            """{"name":"Notes","change":"added","ranges":["A1"]},{"name":"Old","change":"removed"}]}""")
        assertEquals(listOf("'Q3': B2:C4, D5, column widths", "Added 'Notes': A1", "Removed 'Old'"), SheetsAgent.summaryLines(summary))
        assertTrue(SheetsAgent.summaryLines(JSONObject("""{"changed":false,"sheets":[],"summary":"Nothing changed."}""")).isEmpty())
    }

    /** Documents where writing fails (a full disk): every create throws. */
    private class FailingFolder(private val inner: DocsFolder) : DocsFolder by inner {
        override fun create(name: String, bytes: ByteArray) = throw java.io.IOException("No space left on device")
    }

    companion object {
        const val SET_A1 = """[{"id":"cell.set","params":{"cell":"A1","input":"42"}}]"""
        val DROPPED = SheetWarning("pivot_dropped", "Pivot tables are dropped", SheetWarning.Effect.DROPPED, "Sheet1", "pivot tables")
    }
}
