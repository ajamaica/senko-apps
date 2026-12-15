package com.usesenko.app.office

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** Chat links and cards that open the editor: only a `.docx` directly in Documents (SPEC B.1, G). iOS mirror: testEditableDocumentLinks. */
class OfficeLinksTest {
    private val root: File = Files.createTempDirectory("office-links").toFile()
    private val documents = File(root, "Documents").apply { mkdirs() }

    private fun file(name: String, folder: File = documents) = File(folder, name).apply { parentFile.mkdirs(); writeText("x") }

    @Test fun aDocxDirectlyInDocumentsIsEditable() {
        val doc = file("Q3 Report.docx")
        assertEquals(doc.canonicalFile, OfficeLinks.editableDocument(documents, doc))
        val upper = file("Notes.DOCX")
        assertEquals(upper.canonicalFile, OfficeLinks.editableDocument(documents, upper))
        // The same file through a spelling with `.` and `..` is the same document.
        assertEquals(doc.canonicalFile, OfficeLinks.editableDocument(documents, File(documents, "sub/../Q3 Report.docx")))
    }

    @Test fun anythingElseIsNot() {
        assertNull("a subfolder", OfficeLinks.editableDocument(documents, file("sub/Inner.docx")))
        assertNull("not a docx", OfficeLinks.editableDocument(documents, file("Notes.pdf")))
        assertNull("a .doc", OfficeLinks.editableDocument(documents, file("Old.doc")))
        assertNull("the workspace", OfficeLinks.editableDocument(documents, file("x.docx", File(root, "workspace"))))
        assertNull("missing", OfficeLinks.editableDocument(documents, File(documents, "Missing.docx")))
        assertNull("a folder", OfficeLinks.editableDocument(documents, File(documents, "Folder.docx").apply { mkdirs() }))
        assertNull("only the extension", OfficeLinks.editableDocument(documents, file(".docx")))
    }

    @Test fun aLinkCountsOnlyWhenItStaysInDocuments() {
        val target = file("Real.docx")
        val inside = File(documents, "Alias.docx").toPath().let { Files.createSymbolicLink(it, target.toPath()).toFile() }
        assertEquals(target.canonicalFile, OfficeLinks.editableDocument(documents, inside))
        val outside = file("Secret.docx", File(root, "elsewhere"))
        val escape = Files.createSymbolicLink(File(documents, "Escape.docx").toPath(), outside.toPath()).toFile()
        assertNull(OfficeLinks.editableDocument(documents, escape))
    }

    @Test fun aFileReachedThroughALinkToTheRealDocumentsFolderMatches() {
        val doc = file("Plan.docx")
        val alias = Files.createSymbolicLink(File(root, "alias").toPath(), documents.toPath()).toFile()
        assertEquals(doc.canonicalFile, OfficeLinks.editableDocument(documents, File(alias, "Plan.docx")))
        val sheet = file("Plan.xlsx")
        assertEquals(sheet.canonicalFile, OfficeLinks.editableSheet(documents, File(alias, "Plan.xlsx")))
    }

    @Test fun aDocumentsFolderThatIsALinkOpensNothing() {
        // The guest moved Documents away and left a link in its place: its target's files are not documents.
        val elsewhere = File(root, "elsewhere").apply { mkdirs() }
        file("Plan.docx", elsewhere)
        file("Plan.xlsx", elsewhere)
        val linked = File(root, "linked")
        Files.createSymbolicLink(linked.toPath(), elsewhere.toPath())
        assertNull(OfficeLinks.editableDocument(linked, File(linked, "Plan.docx")))
        assertNull(OfficeLinks.editableSheet(linked, File(linked, "Plan.xlsx")))
        assertNull(OfficeLinks.cardDocument(linked, "/var/senko/shared/Documents/Plan.docx"))
    }

    @Test fun aCardPathMapsToItsDocument() {
        val doc = file("Q3 Report.docx")
        assertEquals(doc.canonicalFile, OfficeLinks.cardDocument(documents, "/var/senko/shared/Documents/Q3 Report.docx"))
        assertNull(OfficeLinks.cardDocument(documents, "/var/senko/shared/Documents/Missing.docx"))
        assertNull(OfficeLinks.cardDocument(documents, "/var/senko/shared/Documents/../Q3 Report.docx"))
        assertNull(OfficeLinks.cardDocument(documents, "/var/senko/workspace/Q3 Report.docx"))
    }
}
