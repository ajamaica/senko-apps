package com.usesenko.app.office.core

import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** What the fake core did, shared by every session it opened. */
private class CoreLog {
    var pdfCalls = 0
    val edits = mutableListOf<String>()
}

/**
 * The Rust core's place in the command layer, faked: a document is its text (a real `.docx` reads as "Fake body"),
 * Markdown is that text, and `.docx` and PDF are that text's bytes. The command layer's own rules (paths, names,
 * exports, open documents) are what these tests pin; WordCraft's model is DocsCommandCoreTest's (the shared cases on
 * the real core).
 */
private class FakeCore(bytes: ByteArray, private val log: CoreLog) : DocsCoreSession {
    private var text = if (bytes.size > 1 && bytes[0] == 0x50.toByte() && bytes[1] == 0x4B.toByte()) "Fake body" else bytes.toString(Charsets.UTF_8)

    override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?): String =
        JSONObject().put("format", format).put("content", "<!-- b:1-fake -->\n$text\n").put("ids", JSONArray().put("1-fake")).toString()

    override suspend fun outline(): String = JSONObject()
        .put("blocks", JSONArray().put(JSONObject().put("id", "1-fake").put("type", "paragraph").put("text", text)))
        .put("plainText", text).toString()

    override suspend fun prepareAgentEdit(ops: ByteArray): Pair<String, ByteArray> {
        log.edits += ops.toString(Charsets.UTF_8)
        val summary = JSONObject().put("revision", 2).put("blocks", 1).put("plainText", text).put("changed", JSONArray().put("1-fake"))
        return summary.toString() to text.toByteArray(Charsets.UTF_8)
    }

    override suspend fun commitEdit() {}
    override suspend fun cancelEdit() {}
    override suspend fun markdown(): String = text
    override suspend fun setMarkdown(markdown: String) { text = markdown }
    override suspend fun docx(): ByteArray = text.toByteArray(Charsets.UTF_8)

    override suspend fun pdf(): ByteArray {
        log.pdfCalls++
        return "%PDF-1.4 $text".toByteArray(Charsets.UTF_8)
    }

    override fun close() {}
}

/** A document "open in the editor": its own core session, which the command uses instead of the file. */
private class FakeOpenDocument(val core: FakeCore) : DocsOpenDocument {
    override fun prepareForAgent() {}
    override val coreSession: DocsCoreSession get() = core
}

/** A temp Documents folder and a fake [DocsEnvironment]. `/var/senko/workspace/X` resolves to `workspace/X`. */
private class Harness {
    val root: File = OfficeFixtures.temporaryDirectory()
    val documents = File(root, "Documents").apply { mkdirs() }
    val workspace = File(root, "workspace").apply { mkdirs() }
    val inputs = mutableMapOf<String, String>()
    val binaries = mutableMapOf<String, ByteArray>()
    val open = mutableMapOf<String, FakeOpenDocument>()
    var show = DocsShowResult.SHOWN
    /** Guest folders the user locked: prefixes of normalized paths. */
    var locked = listOf<String>()
    /** Where `/var/senko/workspace/docs/` points (tests aim it at Documents). */
    var docsAlias: File? = null
    val shown = mutableListOf<File>()
    val log = CoreLog()

    val env = DocsEnvironment(
        documentsDir = documents,
        template = { name -> OfficeFixtures.template(name).readBytes() },
        readInput = { path -> inputs[path] },
        readBinary = { path -> binaries[path] },
        resolveOutput = { path ->
            val prefix = "/var/senko/workspace/"
            val alias = docsAlias
            when {
                alias != null && path.startsWith(prefix + "docs/") -> File(alias, path.removePrefix(prefix + "docs/"))
                path.startsWith(prefix) -> File(workspace, path.removePrefix(prefix))
                else -> null
            }
        },
        openDocument = { file -> open[file.name] },
        showInEditor = { file ->
            shown += file
            show
        },
        isLocked = { path -> locked.any { path.startsWith(it) } },
        openCore = { _, bytes -> FakeCore(bytes, log) },
    )

    fun run(vararg args: String) = runBlocking { DocsCommand.run(args.toList(), env) }

    fun file(name: String) = File(documents, name)

    fun add(name: String, source: String) = OfficeFixtures.url("$source.docx").copyTo(file(name))

    fun listing(): List<String> = documents.list().orEmpty().sorted()
}

/** JSON values as plain maps, lists, strings, booleans and Long / Double numbers, for comparing. */
private fun plain(value: Any?): Any? = when (value) {
    is JSONObject -> value.keys().asSequence().associateWith { plain(value.get(it)) }
    is JSONArray -> (0 until value.length()).map { plain(value.get(it)) }
    is Map<*, *> -> value.entries.associate { it.key.toString() to plain(it.value) }
    is List<*> -> value.map(::plain)
    JSONObject.NULL -> null
    is Double, is Float -> (value as Number).toDouble().let { if (it == Math.floor(it)) it.toLong() else it }
    is Number -> value.toLong()
    else -> value
}

/**
 * `senko-docs` (SPEC.md "Agent tool and Draft with Senko" B): parsing, names, paths, the Documents folder, open
 * documents, exports and the output, pinned by agent/help.txt and agent/name-cases.json, with the core faked. The
 * document work itself is the Rust core's (DocsCommandCoreTest replays wordcraft/ai/command-cases.json on it on the
 * device). iOS mirror: DocsCommandTests.swift.
 */
class DocsCommandTest {
    @Suppress("UNCHECKED_CAST")
    @Test fun theCasesCoverEveryErrorCode() {
        val cases = (OfficeFixtures.json("wordcraft/ai/command-cases.json") as Map<String, Any?>)["cases"] as List<Map<String, Any?>>
        assertEquals(
            setOf("invalid_args", "outside_documents", "not_found", "unsupported", "stale_ids", "invalid_ops", "protected_block", "unknown_style", "busy", "io_error"),
            cases.mapNotNull { it["code"] as String? }.toSet(),
        )
    }

    @Suppress("UNCHECKED_CAST")
    @Test fun sharedNameCases() {
        val cases = (OfficeFixtures.json("agent/name-cases.json") as Map<String, Any?>)["cases"] as List<Map<String, Any?>>
        assertTrue(cases.map { it["name"] }.containsAll(listOf("different case", "NFC request, NFD on disk", "ambiguous by case")))
        for (c in cases) {
            val name = c["name"] as String
            val result = DocsCommand.matchName(c["request"] as String, c["entries"] as List<String>)
            assertEquals(name, c["match"], result.match)
            assertEquals(name, c["ambiguous"], result.ambiguous)
        }
    }

    // Open documents

    /**
     * A document open in the editor is read and edited through the editor's own session, by whatever spelling the agent
     * uses; the editor's session writes its document.
     */
    @Test fun aDifferentSpellingStillEditsThroughTheOpenEditor() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val open = FakeOpenDocument(FakeCore("Typing in the editor".toByteArray(), h.log))
        h.open["Plain.docx"] = open
        assertTrue("what the editor shows", h.run("read", "senko://shared/Documents/PLAIN.docx").data!!.getString("content").contains("Typing in the editor"))
        h.inputs["/in/more.md"] = "More"
        val result = h.run("append", "senko://shared/Documents/PLAIN.docx", "--markdown", "/in/more.md")
        assertEquals(result.message, 0, result.exit)
        assertEquals("/var/senko/shared/Documents/Plain.docx", result.data!!.getString("path"))
        assertEquals("one edit on the editor's session", 1, h.log.edits.size)
        assertEquals("the editor's session wrote its document", "Typing in the editor", h.file("Plain.docx").readText())
    }

    @Test fun exportRefusesAnOutputThatResolvesIntoDocuments() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        h.docsAlias = h.documents
        val before = h.listing()
        val result = h.run("export", "Plain", "--to", "md", "--out", "/var/senko/workspace/docs/Plain.md")
        assertEquals("invalid_args", result.code)
        assertTrue(result.message!!.contains("exports don't go in /var/senko/shared/Documents"))
        assertEquals(before, h.listing())
    }

    @Test fun helpMatchesTheSharedText() {
        assertEquals(OfficeFixtures.url("agent/help.txt").readText(), DocsCommand.HELP + "\n")
        for (command in DocsCommand.COMMANDS) {
            val pattern = if (command == "list") "\n  senko-docs list\n" else "\n  senko-docs $command \""
            assertTrue(command, DocsCommand.HELP.contains(pattern))
        }
    }

    @Test fun listReturnsDocxFilesInDocuments() {
        val h = Harness()
        h.add("Report.docx", "fixtures/01-plain")
        h.add("alpha.docx", "fixtures/01-plain")
        File(h.documents, "notes.txt").writeText("ignored")
        val open = FakeOpenDocument(FakeCore("open".toByteArray(), h.log))
        h.open["Report.docx"] = open
        val out = h.run("list")
        assertEquals(0, out.exit)
        assertEquals("list", out.action)
        val docs = out.data!!.getJSONArray("documents")
        assertEquals(2, docs.length())
        assertEquals("alpha.docx", docs.getJSONObject(0).getString("name"))
        assertFalse(docs.getJSONObject(0).getBoolean("open"))
        assertEquals("Report.docx", docs.getJSONObject(1).getString("name"))
        assertTrue(docs.getJSONObject(1).getBoolean("open"))
    }

    @Test fun insertImagePathExpandsToBase64Data() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47)
        h.binaries["/var/senko/attachments/pic.png"] = png
        h.inputs["/in/ops.json"] = """[{"op":"insert_image","id":"1-fake","path":"/var/senko/attachments/pic.png","width":240}]"""
        val out = h.run("edit", "Plain", "--ops", "/in/ops.json")
        assertEquals(out.message, 0, out.exit)
        val sent = JSONArray(h.log.edits.single()).getJSONObject(0)
        assertEquals("insert_image", sent.getString("op"))
        assertFalse(sent.has("path"))
        assertEquals(java.util.Base64.getEncoder().encodeToString(png), sent.getString("data"))
        assertEquals(240, sent.getInt("width"))

        h.inputs["/in/missing.json"] = """[{"op":"insert_image","id":"1-fake","path":"/var/senko/attachments/missing.png"}]"""
        val failed = h.run("edit", "Plain", "--ops", "/in/missing.json")
        assertEquals("invalid_args", failed.code)
        assertEquals(2, failed.exit)
    }

    @Test fun helpFlagPrintsTheHelp() {
        val h = Harness()
        for (args in listOf(emptyList(), listOf("--help"), listOf("read", "x", "-h"))) {
            val result = h.run(*args.toTypedArray())
            assertEquals(0, result.exit)
            assertEquals("help", result.action)
            assertEquals(DocsCommand.HELP, result.message)
        }
    }

    @Test fun isWrite() {
        assertTrue(DocsCommand.isWrite(listOf("create", "x")))
        assertTrue(DocsCommand.isWrite(listOf("edit", "x", "--ops", "/o")))
        assertTrue(DocsCommand.isWrite(listOf("append", "x", "--markdown", "/m")))
        assertTrue(DocsCommand.isWrite(listOf("--compact", "export", "x", "--to", "md")))
        assertFalse(DocsCommand.isWrite(listOf("list")))
        assertFalse(DocsCommand.isWrite(listOf("read", "x")))
        assertFalse(DocsCommand.isWrite(listOf("outline", "x")))
        assertFalse(DocsCommand.isWrite(listOf("open", "x")))
        assertFalse(DocsCommand.isWrite(emptyList()))
        assertFalse(DocsCommand.isWrite(listOf("frob")))
        assertFalse(DocsCommand.isWrite(listOf("create", "x", "--help")))
    }

    @Test fun documentUrlAndLink() {
        val dir = OfficeFixtures.temporaryDirectory()
        fun name(raw: String) = DocsCommand.documentUrl(raw, dir)?.name
        assertEquals("Notes.docx", name("Notes"))
        assertEquals("Notes.DOCX", name("Notes.DOCX"))
        assertEquals("Q3 Report.docx", name("/var/senko/shared/Documents/Q3 Report.docx"))
        assertEquals("Q3 Report.docx", name("senko://shared/Documents/Q3%20Report.docx"))
        assertEquals("Résumé.docx", name("senko://shared/Documents/R%C3%A9sum%C3%A9.docx"))
        assertEquals("....docx", name("..."))
        for (raw in listOf("", ".", "..", ".docx", "..docx", "a/b", "../x.docx", "/var/senko/shared/Documents/Notes",
                "/var/senko/shared/Documents/sub/x.docx", "/var/senko/workspace/x.docx", "senko://shared/x.docx",
                "senko://shared/Documents/a%2Fb.docx", "senko://shared/Documents/%zz.docx", "senko://shared/Documents/%C3.docx", "x\u0000y")) {
            assertNull(raw, DocsCommand.documentUrl(raw, dir))
        }
        assertEquals("senko://shared/Documents/R%C3%A9sum%C3%A9%202026%20%28draft%29.docx", DocsCommand.link(File(dir, "Résumé 2026 (draft).docx")))
    }

    // create

    @Test fun createWritesTheCoresDocumentWithACardAndALink() {
        val h = Harness()
        h.inputs["/in/a.md"] = "Hello  world"
        val result = h.run("create", "Q3 Report", "--from-markdown", "/in/a.md")
        assertEquals(result.message, 0, result.exit)
        assertEquals("the core's .docx", "Hello  world", h.file("Q3 Report.docx").readText())
        val data = result.data!!
        assertEquals("senko://shared/Documents/Q3%20Report.docx", data.getString("link"))
        assertEquals(2, data.getInt("words"))
        val card = data.getString("card")
        assertTrue(card.startsWith("```document\n"))
        assertTrue(card.endsWith("\n```"))
        val parsed = DocsCard.parse(card.removePrefix("```document\n").removeSuffix("\n```"))!!
        assertEquals("/var/senko/shared/Documents/Q3 Report.docx", parsed.path)
        assertEquals("Q3 Report", parsed.title)
        assertEquals("Hello  world", parsed.preview)
        assertEquals(data.getString("link"), parsed.link)
        // Without Markdown the template goes in as it is.
        assertEquals(0, h.run("create", "Blank").exit)
        assertTrue(OfficeFixtures.template("blank").readBytes().contentEquals(h.file("Blank.docx").readBytes()))
    }

    @Test fun createNeverOverwrites() {
        val h = Harness()
        h.add("Notes.docx", "fixtures/01-plain")
        val before = h.file("Notes.docx").readBytes()
        val result = h.run("create", "notes")
        assertEquals("/var/senko/shared/Documents/notes 2.docx", result.data!!.getString("path"))
        assertTrue(before.contentEquals(h.file("Notes.docx").readBytes()))
        assertEquals(listOf("Notes.docx", "notes 2.docx"), h.listing())
    }

    // export and open

    @Test fun exportMarkdownAndPdf() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val md = h.run("export", "Plain", "--to", "md")
        assertEquals(0, md.exit)
        assertEquals("/var/senko/workspace/Plain.md", md.data!!.getString("out"))
        assertEquals("senko://workspace/Plain.md", md.data!!.getString("link"))
        assertEquals("Fake body", File(h.workspace, "Plain.md").readText())
        assertEquals(0, h.log.pdfCalls)

        val pdf = h.run("export", "Plain", "--to", "pdf", "--out", "/var/senko/workspace/My Plain.pdf")
        assertEquals(pdf.message, 0, pdf.exit)
        assertEquals(1, h.log.pdfCalls)
        assertEquals("senko://workspace/My%20Plain.pdf", pdf.data!!.getString("link"))
        assertTrue(File(h.workspace, "My Plain.pdf").readText().startsWith("%PDF"))
        // An existing export is replaced.
        h.run("export", "Plain", "--to", "pdf", "--out", "/var/senko/workspace/My Plain.pdf")
        assertEquals(2, h.log.pdfCalls)
    }

    @Test fun openMapsTheEditorResult() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val shown = h.run("open", "Plain")
        assertEquals(0, shown.exit)
        assertEquals(mapOf("path" to "/var/senko/shared/Documents/Plain.docx", "title" to "Plain", "opened" to true), plain(shown.data))
        assertEquals(listOf(h.file("Plain.docx").canonicalFile), h.shown.map { it.canonicalFile })
        h.show = DocsShowResult.ALREADY_OPEN
        assertEquals(
            mapOf("path" to "/var/senko/shared/Documents/Plain.docx", "title" to "Plain", "opened" to true, "already_open" to true),
            plain(h.run("open", "Plain").data),
        )
        h.show = DocsShowResult.BUSY
        val busy = h.run("open", "Plain")
        assertEquals("busy", busy.code)
        assertEquals(1, busy.exit)
        assertEquals("Another document is open in the editor. Ask the user to close it first.", busy.message)
        // SPEC B.8: another screen covers the app, so the editor can't show.
        h.show = DocsShowResult.COVERED
        val covered = h.run("open", "Plain")
        assertEquals("busy", covered.code)
        assertEquals(1, covered.exit)
        assertNull(covered.data)
        assertEquals("Another screen is open in Senko, so the editor can't show. Ask the user to close it first.", covered.message)
    }

    // Export targets (iOS Task 3 fix rounds 2 and 3)

    @Test fun guestPathsAreNormalized() {
        assertEquals("/var/s2/workspace/x.md", DocsCommand.normalizedGuestPath("/var/senko/workspace/../../s2/workspace/x.md"))
        assertEquals("/var", DocsCommand.normalizedGuestPath("/var/senko/workspace/../.."))
        assertEquals("/etc/passwd", DocsCommand.normalizedGuestPath("/../../etc/./passwd"))
        assertEquals("/var/senko/workspace/x.md", DocsCommand.normalizedGuestPath("/var/senko/shared/../workspace//x.md"))
        assertEquals("/", DocsCommand.normalizedGuestPath("/.."))
        assertEquals("x/../y", DocsCommand.normalizedGuestPath("x/../y"))
    }

    @Test fun anOutThatCollapsesIntoDocumentsIsRefused() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        for (out in listOf("/var/senko/workspace/../shared/Documents/x.md", "/var/senko/shared/./Documents/x.md",
                "/var/senko/shared/Documents/../Documents/Plain.docx", "/var/senko//shared/Documents/x.md")) {
            val refused = h.run("export", "Plain", "--to", "md", "--out", out)
            assertEquals(out, "invalid_args", refused.code)
            assertTrue(out, refused.message!!.contains("exports don't go in /var/senko/shared/Documents"))
        }
        assertEquals(listOf("Plain.docx"), h.listing())
    }

    @Test fun aLockedFolderIsNeverWritten() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        File(h.workspace, "locked").mkdirs()
        h.locked = listOf("/var/senko/workspace/locked/")
        for (out in listOf("/var/senko/workspace/locked/x.md", "/var/senko/workspace/other/../locked/x.md")) {
            val refused = h.run("export", "Plain", "--to", "md", "--out", out)
            assertEquals(out, "invalid_args", refused.code)
            assertTrue(out, refused.message!!.contains("that folder is locked"))
        }
        assertEquals(0, File(h.workspace, "locked").list()!!.size)
    }

    @Test fun reexportingReplacesTheEarlierExport() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        File(h.workspace, "Plain.md").writeText("stale")
        val expected = "Fake body"
        repeat(2) {
            val out = h.run("export", "Plain", "--to", "md")
            assertEquals(out.message, 0, out.exit)
            assertEquals(expected, File(h.workspace, "Plain.md").readText())
        }
        assertEquals(listOf("Plain.md"), h.workspace.list()!!.sorted())

        // The document was renamed in case only: the default export replaces the old-case export.
        File(h.workspace, "Plain.md").delete()
        File(h.workspace, "plain.md").writeText("old")
        File(h.workspace, "PLAIN.MD.d").mkdirs()
        val renamed = h.run("export", "Plain", "--to", "md")
        assertEquals(renamed.message, 0, renamed.exit)
        assertEquals(listOf("PLAIN.MD.d", "Plain.md"), h.workspace.list()!!.sorted())
        assertEquals(expected, File(h.workspace, "Plain.md").readText())

        // An explicit --out never removes another file, whatever its case.
        File(h.workspace, "notes.md").writeText("keep")
        // (On a case-insensitive volume, such as the JVM tests' macOS one, Notes.md is notes.md.)
        val caseSensitive = !File(h.workspace, "NOTES.md").exists()
        val explicit = h.run("export", "Plain", "--to", "md", "--out", "/var/senko/workspace/Notes.md")
        assertEquals(explicit.message, 0, explicit.exit)
        assertEquals(expected, File(h.workspace, "Notes.md").readText())
        if (caseSensitive) assertEquals("keep", File(h.workspace, "notes.md").readText())
    }

    @Test fun aDefaultExportLeavesAFolderWithItsName() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val folder = File(h.workspace, "Plain.md").apply { mkdirs() }
        File(folder, "keep.txt").writeText("inside")
        File(h.workspace, "PLAIN.md.txt").writeText("other")
        val out = h.run("export", "Plain", "--to", "md")
        assertEquals("io_error", out.code)
        assertEquals(1, out.exit)
        assertEquals("inside", File(folder, "keep.txt").readText())
        assertEquals("nothing is removed or left behind", listOf("PLAIN.md.txt", "Plain.md"), h.workspace.list()!!.sorted())
        // A link there is not a regular file either: it is left alone.
        folder.deleteRecursively()
        val target = File(h.root, "elsewhere.md").apply { writeText("target") }
        Files.createSymbolicLink(File(h.workspace, "Plain.md").toPath(), target.toPath())
        assertEquals("io_error", h.run("export", "Plain", "--to", "md").code)
        assertEquals("target", target.readText())
        assertTrue(Files.isSymbolicLink(File(h.workspace, "Plain.md").toPath()))
    }

    @Test fun anExplicitOutNeverReplacesAFolder() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val folder = File(h.workspace, "out").apply { mkdirs() }
        val out = h.run("export", "Plain", "--to", "md", "--out", "/var/senko/workspace/out")
        assertEquals("io_error", out.code)
        assertTrue(folder.isDirectory)
    }

    // Paths (Review Focus 5)

    @Test fun pathsOutsideTheDocumentsFolderAreRefused() {
        val h = Harness()
        val outside = File.createTempFile("outside", ".docx")
        OfficeFixtures.fixture("01-plain.docx").copyTo(outside, overwrite = true)
        Files.createSymbolicLink(h.file("link.docx").toPath(), outside.toPath())
        File(h.documents, "sub").mkdirs()
        OfficeFixtures.fixture("01-plain.docx").copyTo(h.file("sub/x.docx"))
        val outsideBytes = outside.readBytes()
        val before = h.listing()
        h.inputs["/in/a.md"] = "Hi"
        h.inputs["/in/ops.json"] = """[{"op":"insert_after","id":"start","markdown":"Hi"}]"""
        for (path in listOf("../x.docx", "/var/senko/shared/Documents/sub/x.docx", "/var/senko/workspace/x.docx",
                "senko://shared/x.docx", "link.docx", "/var/senko/shared/Documents/link.docx")) {
            for (args in listOf(listOf("create", path), listOf("read", path), listOf("edit", path, "--ops", "/in/ops.json"),
                    listOf("append", path, "--markdown", "/in/a.md"), listOf("export", path, "--to", "md"), listOf("open", path))) {
                val result = h.run(*args.toTypedArray())
                assertEquals(args.joinToString(" "), "outside_documents", result.code)
                assertEquals(args.joinToString(" "), 2, result.exit)
            }
        }
        assertEquals(before, h.listing())
        assertTrue(outsideBytes.contentEquals(outside.readBytes()))
        assertEquals(0, h.workspace.list()!!.size)
        assertTrue(h.shown.isEmpty())
    }

    @Test fun namesWithSpacesAndUnicodeWork() {
        val h = Harness()
        h.inputs["/in/a.md"] = "Hola"
        val created = h.run("create", "Résumé 2026 (draft)", "--from-markdown", "/in/a.md")
        assertEquals(0, created.exit)
        assertEquals("/var/senko/shared/Documents/Résumé 2026 (draft).docx", created.data!!.getString("path"))
        assertEquals("senko://shared/Documents/R%C3%A9sum%C3%A9%202026%20%28draft%29.docx", created.data!!.getString("link"))
        for (path in listOf("Résumé 2026 (draft)", "Résumé 2026 (draft).docx", "/var/senko/shared/Documents/Résumé 2026 (draft).docx",
                "senko://shared/Documents/R%C3%A9sum%C3%A9%202026%20%28draft%29.docx")) {
            val read = h.run("read", path)
            assertEquals(path, 0, read.exit)
            assertEquals(path, "Résumé 2026 (draft)", read.data!!.getString("title"))
            assertTrue(path, read.data!!.getString("content").contains("Hola"))
        }
    }

    /** I2: a platform refusal (a locked folder) is invalid_args with its message, and nothing is written. */
    @Test fun aRefusedOutputIsInvalidArgs() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val env = DocsEnvironment(
            documentsDir = h.env.documentsDir, template = h.env.template, readInput = h.env.readInput,
            resolveOutput = { throw DocsCommand.Refused("Can't write to $it: it is in a read-only mounted folder.") },
            openDocument = h.env.openDocument, showInEditor = h.env.showInEditor, openCore = h.env.openCore,
        )
        val result = runBlocking { DocsCommand.run(listOf("export", "Plain", "--to", "md", "--out", "/var/senko/mounts/Locked/x.md"), env) }
        assertEquals("invalid_args", result.code)
        assertEquals(2, result.exit)
        assertEquals("Can't write to /var/senko/mounts/Locked/x.md: that folder is locked (read-only). Use a path such as /var/senko/workspace/Plain.md.", result.message)
        assertEquals(0, h.workspace.list()!!.size)
    }

    /** Review N6: a link at --out (or at the default name) is replaced by the export, never written through. */
    @Test fun aLinkAtTheOutputIsReplaced() {
        val h = Harness()
        h.add("Plain.docx", "fixtures/01-plain")
        val target = File(h.root, "target.md").apply { writeText("target") }
        Files.createSymbolicLink(File(h.workspace, "link.md").toPath(), target.toPath())
        val result = h.run("export", "Plain", "--to", "md", "--out", "/var/senko/workspace/link.md")
        assertEquals(result.message, 0, result.exit)
        assertFalse(Files.isSymbolicLink(File(h.workspace, "link.md").toPath()))
        assertEquals("target", target.readText())
        assertEquals("Fake body", File(h.workspace, "link.md").readText())
    }
}
