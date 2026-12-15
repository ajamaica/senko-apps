package com.usesenko.app.office.docs.ask

import com.usesenko.app.office.core.DocAutosaveScheduler
import com.usesenko.app.office.core.DocScheduledWork
import com.usesenko.app.office.core.DocsCommand
import com.usesenko.app.office.core.DocsCoreSession
import com.usesenko.app.office.core.DocsEnvironment
import com.usesenko.app.office.core.DocsShowResult
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeDocumentId
import com.usesenko.app.office.core.OfficeFixtures
import com.usesenko.app.office.sheets.ask.SheetsDocumentId
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.attribute.UserDefinedFileAttributeView
import java.util.UUID

/**
 * Docs' stable id (phase 5 plan, stable id; ruling R1): `user.senko.doc.id` stamped with `user.senko.doc.inode`, by the
 * rules Sheets keeps (OfficeDocumentId, shared). A rename or move keeps it, a copy gets a new one, a lone file whose inode
 * changed keeps it, and Senko's own writes (the editor's save, senko-docs, Ask's edits) put it back. Review Focus 5. iOS
 * twin: DocsDocumentIDTests.swift.
 */
class DocsDocumentIdTest {
    /** Extended attributes through NIO (macOS and Linux), and the inode; as the device's Os calls. */
    internal object NioAttributes : OfficeDocumentId.FileAttributes {
        private fun view(file: File) =
            Files.getFileAttributeView(file.toPath(), UserDefinedFileAttributeView::class.java, LinkOption.NOFOLLOW_LINKS)

        /** NIO adds Linux's `user.` namespace itself. */
        private fun key(name: String) = name.removePrefix("user.")

        override fun read(file: File, name: String): String? = runCatching {
            val view = view(file)
            if (key(name) !in view.list()) return null
            val buffer = ByteBuffer.allocate(view.size(key(name)))
            view.read(key(name), buffer)
            buffer.flip()
            Charsets.UTF_8.decode(buffer).toString()
        }.getOrNull()

        override fun write(file: File, name: String, value: String): Boolean =
            runCatching { view(file).write(key(name), ByteBuffer.wrap(value.toByteArray())) }.isSuccess

        override fun remove(file: File, name: String) {
            runCatching { view(file).delete(key(name)) }
        }

        override fun inode(file: File): Long? =
            runCatching { Files.getAttribute(file.toPath(), "unix:ino", LinkOption.NOFOLLOW_LINKS) as Long }.getOrNull()

        /** A copy that carries the attributes (a file manager's Duplicate, `cp -p`). */
        fun copyWithAttributes(from: File, to: File) {
            Files.copy(from.toPath(), to.toPath())
            val source = view(from)
            for (name in source.list()) {
                val buffer = ByteBuffer.allocate(source.size(name))
                source.read(name, buffer)
                buffer.flip()
                view(to).write(name, buffer)
            }
        }
    }

    private val root = OfficeFixtures.temporaryDirectory()
    private val docs = File(root, "Documents")
    private val store = DocumentStore(docs)

    @Before fun setUp() {
        OfficeDocumentId.attributes = NioAttributes
    }

    @After fun tearDown() {
        OfficeDocumentId.attributes = OfficeDocumentId.OsAttributes
        root.deleteRecursively()
    }

    private fun blank(name: String = "Report"): File = store.create(name, OfficeFixtures.template("blank").readBytes())

    @Test fun theKeysAreDocsOwnAndSheetsKeepsItsOwn() {
        assertEquals("user.senko.doc.id", DocsDocumentId.ATTRIBUTE)
        assertEquals("user.senko.doc.inode", DocsDocumentId.INODE_ATTRIBUTE)
        assertEquals("Sheets' keys are unchanged", "user.senko.sheet.id", SheetsDocumentId.ATTRIBUTE)
        assertEquals("user.senko.sheet.inode", SheetsDocumentId.INODE_ATTRIBUTE)
        val file = blank()
        val id = DocsDocumentId.id(file)
        assertEquals(id, NioAttributes.read(file, "user.senko.doc.id"))
        assertNull("a document's id is never a sheet's", NioAttributes.read(file, "user.senko.sheet.id"))
        assertNull("and Sheets doesn't see it", SheetsDocumentId.stored(file))
    }

    @Test fun theIdSurvivesARenameAndAMove() {
        val file = blank()
        val id = DocsDocumentId.id(file)
        assertTrue(runCatching { UUID.fromString(id) }.isSuccess)
        assertEquals("assigned once and kept", id, DocsDocumentId.id(file))
        val renamed = store.rename(file, "Q3 Report")
        assertEquals(id, DocsDocumentId.stored(renamed))
        assertEquals("Q3 Report.docx", DocsDocumentId.fileFor(id, docs)?.name)
        // A move within the folder (another app's rename to a new name) keeps the inode, so the stamp still matches.
        val moved = File(docs, "Moved.docx")
        assertTrue(renamed.renameTo(moved))
        assertEquals(id, DocsDocumentId.id(moved))
        assertEquals("Moved.docx", DocsDocumentId.fileFor(id, docs)?.name)
        assertNull(DocsDocumentId.fileFor(UUID.randomUUID().toString(), docs))
        moved.delete()
        assertNull("a deleted document isn't found", DocsDocumentId.fileFor(id, docs))
    }

    @Test fun aCopyGetsANewIdAndTheOriginalKeepsIts() {
        val file = blank()
        val id = DocsDocumentId.id(file)
        val copy = File(docs, "Report copy.docx")
        NioAttributes.copyWithAttributes(file, copy)
        assertEquals("the copy carries the attribute", id, NioAttributes.read(copy, DocsDocumentId.ATTRIBUTE))
        assertNull("a copy's id isn't its own", DocsDocumentId.stored(copy))
        val copyId = DocsDocumentId.id(copy)
        assertNotEquals(id, copyId)
        assertEquals(id, DocsDocumentId.id(file))
        assertEquals("Report.docx", DocsDocumentId.fileFor(id, docs)?.name)
        assertEquals("Report copy.docx", DocsDocumentId.fileFor(copyId, docs)?.name)
    }

    @Test fun aLoneFileWhoseInodeChangedKeepsItsId() {
        val file = blank()
        val id = DocsDocumentId.id(file)
        DocsDocumentId.stampWrongInodeForTesting(file)
        assertEquals(id, DocsDocumentId.stored(file))
        assertEquals(id, DocsDocumentId.id(file))
        assertEquals("stamped again", NioAttributes.inode(file).toString(), NioAttributes.read(file, DocsDocumentId.INODE_ATTRIBUTE))
    }

    @Test fun onlyWordDocumentsCount() {
        val file = blank()
        val id = DocsDocumentId.id(file)
        val sheet = File(docs, "Book.xlsx").apply { writeText("x") }
        OfficeDocumentId.attributes.write(sheet, DocsDocumentId.ATTRIBUTE, id)
        assertEquals("Report.docx", DocsDocumentId.fileFor(id, docs)?.name)
    }

    @Test fun senkosAtomicWriteKeepsTheId() {
        val file = blank()
        val id = DocsDocumentId.id(file)
        DocsDocumentId.write("new bytes".toByteArray(), file)
        assertEquals("new bytes", file.readText())
        assertEquals(id, DocsDocumentId.stored(file))
        assertEquals(NioAttributes.inode(file).toString(), NioAttributes.read(file, DocsDocumentId.INODE_ATTRIBUTE))
    }

    @Test fun theEditorsSaveKeepsTheId() {
        val file = blank()
        val id = DocsDocumentId.id(file)
        val session = DocumentSession(file, DocAutosaveScheduler { _, _ -> DocScheduledWork {} })
        session.externalEdit("typed".toByteArray())
        assertTrue(session.save())
        assertEquals("typed", file.readText())
        assertEquals("the save replaced the file and put the id back", id, DocsDocumentId.stored(file))
    }

    @Test fun senkoDocsEditOnAClosedDocumentKeepsTheId() {
        val file = blank()
        val id = DocsDocumentId.id(file)
        val inputs = mapOf("/in/ops.json" to """[{"op":"replace","id":"1-fake","markdown":"New"}]""")
        val env = DocsEnvironment(
            documentsDir = docs, template = { ByteArray(0) }, readInput = { inputs[it] }, resolveOutput = { null },
            openDocument = { null }, showInEditor = { DocsShowResult.SHOWN }, openCore = { _, _ -> OneBlockCore() },
        )
        val out = runBlocking { DocsCommand.run(listOf("edit", "Report", "--ops", "/in/ops.json"), env) }
        assertEquals(out.message, 0, out.exit)
        assertEquals("edited", file.readText())
        assertEquals(id, DocsDocumentId.stored(file))
    }

    /** A core whose one block's edit writes "edited". */
    private class OneBlockCore : DocsCoreSession {
        override suspend fun readBlocks(format: String, blocks: List<String>?, from: String?) =
            JSONObject().put("format", format).put("content", "x").put("ids", JSONArray().put("1-fake")).toString()
        override suspend fun outline() = JSONObject().put("blocks", JSONArray()).put("plainText", "x").toString()
        override suspend fun prepareAgentEdit(ops: ByteArray): Pair<String, ByteArray> =
            JSONObject().put("revision", 2).put("blocks", 1).put("plainText", "edited").put("changed", JSONArray()).toString() to
                "edited".toByteArray()
        override suspend fun commitEdit() {}
        override suspend fun cancelEdit() {}
        override suspend fun markdown() = "x"
        override suspend fun setMarkdown(markdown: String) {}
        override suspend fun docx() = ByteArray(0)
        override suspend fun pdf() = ByteArray(0)
        override fun close() {}
    }
}
