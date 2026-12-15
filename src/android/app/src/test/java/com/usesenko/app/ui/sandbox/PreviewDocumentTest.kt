package com.usesenko.app.ui.sandbox

import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream

class PreviewDocumentTest {
    @get:Rule val temp = TemporaryFolder()
    private fun item(name: String) = FileItem(File(temp.root, name), name, false, false, 0)

    @Test fun routesSpecializedFormatsBeforeGenericTextAndArchives() {
        val cases = mapOf("photo.PNG" to PreviewKind.GALLERY, "project.pcraft" to PreviewKind.PROJECT,
            "doc.md" to PreviewKind.MARKDOWN, "page.htm" to PreviewKind.HTML, "sample.mp3" to PreviewKind.AUDIO,
            "clip.mp4" to PreviewKind.VIDEO, "book.pdf" to PreviewKind.PDF, "table.tsv" to PreviewKind.TABLE,
            "value.json" to PreviewKind.JSON, "app.apk" to PreviewKind.PACKAGE, "app.xapk" to PreviewKind.PACKAGE,
            "archive.jar" to PreviewKind.ARCHIVE, "report.docx" to PreviewKind.OFFICE, "README" to PreviewKind.TEXT,
            "database.sqlite" to PreviewKind.INFO)
        cases.forEach { (name, kind) -> assertEquals(name, kind, PreviewKind.of(item(name))) }
        assertFalse(PreviewKind.PDF.printable); assertTrue(PreviewKind.TABLE.printable)
    }
    @Test fun textReadStopsAfterLimitAndOneLookaheadByte() {
        var reads = 0
        val endless = object : InputStream() { override fun read(): Int { reads++; return 'x'.code } }
        val result = PreviewDocument.readText(endless)
        assertEquals(512001, reads); assertEquals(512000, result.value.length); assertTrue(result.truncated)
        val exact = PreviewDocument.readText(ByteArrayInputStream(ByteArray(512000) { 'z'.code.toByte() }))
        assertFalse(exact.truncated)
        assertEquals("こんにちは", PreviewDocument.readText("こんにちは".byteInputStream()).value)
    }
    @Test fun jsonPrettyPrintsContainersAndPreservesInvalidInput() {
        assertTrue(PreviewDocument.json(PreviewText("{\"x\":[1,2]}", false)).value.contains("\n"))
        assertTrue(PreviewDocument.json(PreviewText("[1,2]", true)).truncated)
        for (raw in listOf("{unfinished", "42", "null", "")) assertEquals(raw, PreviewDocument.json(PreviewText(raw, false)).value)
    }
    @Test fun tableSupportsQuotedDelimitersNewlinesEscapesAndEmptyFields() {
        val table = PreviewDocument.table(PreviewText("name,value,extra\r\n\"A,B\",\"line1\nline2\",\r\n\"a\"\"b\",,end\r\n", false), ',')
        assertEquals(listOf(listOf("name", "value", "extra"), listOf("A,B", "line1\nline2", ""), listOf("a\"b", "", "end")), table.rows)
        assertEquals(listOf(listOf("")), PreviewDocument.table(PreviewText("\"\"", false), ',').rows)
        assertTrue(PreviewDocument.table(PreviewText("", false), ',').rows.isEmpty())
        assertEquals(listOf(listOf("a", "", "c")), PreviewDocument.table(PreviewText("a\t\tc", false), '\t').rows)
    }
    @Test fun tableCapsRecordsAndTracksByteAndRowLimits() {
        assertFalse(PreviewDocument.table(PreviewText("a\n".repeat(200), false), ',').moreRows)
        val table = PreviewDocument.table(PreviewText("a\n".repeat(201), true), ',')
        assertEquals(200, table.rows.size); assertTrue(table.moreRows); assertTrue(table.byteLimit)
    }
    @Test fun archivesAreSortedBoundedAndNeverExtracted() {
        val file = temp.newFile("archive.zip")
        previewArchiveFixture(file, listOf("z/", "../outside", "a.txt") + (0..2000).map { "entry$it" })
        val entries = PreviewDocument.archive(file)
        assertEquals(2000, entries.size); assertEquals(entries.sortedBy { it.name }, entries)
        assertTrue(entries.single { it.name == "z/" }.directory)
        assertEquals(4L, entries.single { it.name == "a.txt" }.bytes)
        assertFalse(File(temp.root.parentFile, "outside").exists())
    }
    @Test fun galleryIncludesTappedImageAndDoesNotBrowseGuestCacheSiblings() {
        for (name in listOf("z.png", "A.JPG", "other.txt")) temp.newFile(name)
        val selected = item("z.png")
        val gallery = PreviewDocument.gallery(selected)
        assertEquals(listOf("A.JPG", "z.png"), gallery.first.map { it.name }); assertEquals(1, gallery.second)
        assertEquals(listOf(selected.file) to 0, PreviewDocument.gallery(selected.copy(guestPath = "/work/z.png")))
        assertEquals(item("missing.png").file, PreviewDocument.gallery(item("missing.png")).let { it.first[it.second] })
    }
    @Test fun exportRejectsMissingOutputAndPrintEscapesMarkup() {
        val source = temp.newFile("file.txt").apply { writeText("<script>& hello") }
        val bytes = ByteArrayOutputStream(); PreviewTransfer.copy(source, bytes)
        assertArrayEquals(source.readBytes(), bytes.toByteArray())
        assertThrows(IllegalArgumentException::class.java) { PreviewTransfer.copy(source, null) }
        val html = PreviewDocument.printMarkup(source.readText())
        assertFalse(html.contains("<script>")); assertTrue(html.contains("&lt;script&gt;&amp; hello"))
    }
}
