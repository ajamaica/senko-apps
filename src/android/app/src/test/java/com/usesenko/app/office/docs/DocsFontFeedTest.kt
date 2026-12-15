package com.usesenko.app.office.docs

import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.core.DocsFontFeed
import com.usesenko.app.office.docs.core.DocsFontFeed.FontFile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** Which font files the Docs font feed sends to WordCraft, in what order, and what it reports. */
class DocsFontFeedTest {
    @get:Rule val temp = TemporaryFolder()

    private fun names(files: List<FontFile>) = files.map { it.name }

    @Test
    fun documentFamiliesFirstThenSenkosScriptsThenTheRestSmallestFirst() {
        val listed = listOf(
            FontFile("NotoSansCuneiform-Regular.ttf", 500_380),
            FontFile("NotoSansCJK-Regular.ttc", 32_355_424),
            FontFile("NotoSansThai-Regular.ttf", 30_000),
            FontFile("Roboto-Regular.ttf", 2_336_500),
            FontFile("NotoSansKhmer-VF.ttf", 359_788),
            FontFile("NotoSerif-Regular.ttf", 246_740),
            FontFile("NotoSerifCJK-Regular.ttc", 26_273_008),
            FontFile("CutiveMono.ttf", 50_000),
            FontFile("Carlito-Regular.ttf", 600_000),
        )
        assertEquals(
            listOf(
                // Document families, by name.
                "Carlito-Regular.ttf", "CutiveMono.ttf", "NotoSerif-Regular.ttf", "Roboto-Regular.ttf",
                // Senko's scripts (Thai, CJK), by name: sans before serif.
                "NotoSansCJK-Regular.ttc", "NotoSansThai-Regular.ttf", "NotoSerifCJK-Regular.ttc",
                // Everything else, smallest first.
                "NotoSansKhmer-VF.ttf", "NotoSansCuneiform-Regular.ttf",
            ),
            names(DocsFontFeed.order(listed)),
        )
    }

    @Test
    fun neverEmojiNonFontsOrFilesOverTheCoresCap() {
        val listed = listOf(
            FontFile("NotoColorEmoji.ttf", 2_992_136),
            FontFile("NotoColorEmojiFlags.ttf", 872_756),
            FontFile("fonts.xml", 1_000),
            FontFile("Huge-Regular.ttf", DocsFontFeed.MAX_FILE_BYTES + 1),
            FontFile("Exactly-Regular.otf", DocsFontFeed.MAX_FILE_BYTES),
            FontFile("Collection.otc", 10),
            FontFile("Upper.TTF", 20),
        )
        assertEquals(listOf("Collection.otc", "Upper.TTF", "Exactly-Regular.otf"), names(DocsFontFeed.order(listed)))
        assertEquals(listOf("Huge-Regular.ttf"), names(DocsFontFeed.overCap(listed)))
    }

    /** /data/fonts (updatable fonts, in nested folders), /product/fonts and /system/fonts, the
     *  first folder winning for a file name; missing folders and non-files are skipped. */
    @Test
    fun listsEveryFontFolderOnceByName() {
        val data = temp.newFolder("data", "fonts")
        File(data, "files/~~abc/x").mkdirs()
        File(data, "files/~~abc/x/NotoSans-Regular.ttf").writeBytes(ByteArray(3))
        val product = temp.newFolder("product", "fonts")
        File(product, "Oem-Regular.ttf").writeBytes(ByteArray(5))
        val system = temp.newFolder("system", "fonts")
        File(system, "NotoSans-Regular.ttf").writeBytes(ByteArray(7))
        File(system, "Roboto-Regular.ttf").writeBytes(ByteArray(9))
        File(system, "fonts.xml").writeBytes(ByteArray(1))
        val missing = File(temp.root, "nope/fonts")
        val listed = DocsFontFeed.listFonts(listOf(data, product, missing, system)).sortedBy { it.name }
        assertEquals(listOf("NotoSans-Regular.ttf", "Oem-Regular.ttf", "Roboto-Regular.ttf", "fonts.xml"), names(listed))
        assertEquals("the updated copy in /data/fonts wins", 3L, listed.first().size)
        assertEquals(listOf("/data/fonts", "/product/fonts", "/system/fonts"), DocsFontFeed.FONT_DIRS.map { it.path })
    }

    /** Files over the per-file cap, and files the core refuses as over its total, are counted
     *  and named in the report, never fed silently or dropped silently. */
    @Test
    fun theReportNamesFilesRefusedByTheCaps() {
        val listed = listOf(
            FontFile("Roboto-Regular.ttf", 10),
            FontFile("Huge-Regular.ttf", DocsFontFeed.MAX_FILE_BYTES + 1),
            FontFile("NotoSansKhmer-VF.ttf", 20),
        )
        val report = DocsFontFeed.feed(listed = { listed }, read = { ByteArray(it.size.toInt()) }) { bytes ->
            if (bytes.size == 20) throw DocsEngine.BridgeException(DocsEngine.LIMIT, "limit", "Senko holds at most 192 MiB of added fonts.")
            1
        }
        assertEquals(1, report.files)
        assertEquals(listOf("Huge-Regular.ttf", "NotoSansKhmer-VF.ttf"), report.refused)
        assertTrue(report.summary, report.summary.contains("refused 2 [Huge-Regular.ttf, NotoSansKhmer-VF.ttf]"))
    }

    /** Like iOS: any failure reading or adding one file is recorded and the feed goes on; a failure
     *  listing the folders gives an empty report. The feed never throws. */
    @Test
    fun anyFailureIsRecordedAndTheFeedGoesOn() {
        val listed = listOf(FontFile("A-Regular.ttf", 1), FontFile("B-Regular.ttf", 2), FontFile("C-Regular.ttf", 3))
        val report = DocsFontFeed.feed(
            listed = { listed },
            read = { if (it.name.startsWith("A")) throw OutOfMemoryError("read") else ByteArray(it.size.toInt()) },
        ) { bytes -> if (bytes.size == 2) throw IllegalStateException("add") else 1 }
        assertEquals(1, report.files)
        assertEquals(1, report.faces)
        assertEquals(listOf("A-Regular.ttf: unreadable (OutOfMemoryError)", "B-Regular.ttf: IllegalStateException"), report.skipped)

        val broken = DocsFontFeed.feed(listed = { throw SecurityException("no fonts") }) { 1 }
        assertEquals(0, broken.files)
        assertEquals(listOf("font folders: SecurityException"), broken.skipped)
    }

    /** The open answer is read as strictly as iOS's: `warnings` must be strings and `encrypted` a
     *  boolean, or the open fails as `engine` (and the session is closed). */
    @Test
    fun openAnswersAreDecodedStrictly() {
        val fine = DocsEngine.decodeOpened("""{"warnings":["w"],"encrypted":true}""".toByteArray())
        assertEquals(listOf("w") to true, fine)
        for (bad in listOf(
            """{"warnings":[]}""", """{"warnings":[],"encrypted":"yes"}""", """{"warnings":[],"encrypted":null}""",
            """{"encrypted":false}""", """{"warnings":[1],"encrypted":false}""", """{"warnings":"w","encrypted":false}""", "not json",
        )) {
            try {
                DocsEngine.decodeOpened(bad.toByteArray())
                throw AssertionError("accepted $bad")
            } catch (e: DocsEngine.BridgeException) {
                assertEquals(bad, DocsEngine.ENGINE, e.status)
                assertEquals(bad, "engine", e.code)
            }
        }
    }

    /** D2 gate a: CJK files wait for a CJK user or a document that needs them, and nothing is sent twice. */
    @Test
    fun cjkFilesWaitForACjkUserOrADocumentThatNeedsThem() {
        // Paths of their own: the feed remembers what it sent for the rest of the process.
        val files = listOf(
            FontFile("Roboto-Regular.ttf", 100, "/d2a/Roboto-Regular.ttf"),
            FontFile("NotoSansCJK-Regular.ttc", 1_000, "/d2a/NotoSansCJK-Regular.ttc"),
            FontFile("NotoSansThai-Regular.ttf", 50, "/d2a/NotoSansThai-Regular.ttf"),
        )
        assertEquals(listOf("Roboto-Regular.ttf", "NotoSansThai-Regular.ttf"), names(DocsFontFeed.order(files, cjk = false)))
        assertTrue(DocsFontFeed.isCjkLanguage("ja-JP") && DocsFontFeed.isCjkLanguage("zh_Hant") && DocsFontFeed.isCjkLanguage("ko"))
        assertTrue(!DocsFontFeed.isCjkLanguage("en-US") && !DocsFontFeed.isCjkLanguage("th"))
        val read = { f: FontFile -> ByteArray(f.size.toInt()) }
        val startup = DocsFontFeed.feed(listed = { files }, read = read, cjk = false) { 1 }
        assertEquals(2, startup.files)
        // Thai was fed at startup: a document needing it gets nothing new; one needing Han gets the CJK file once.
        assertEquals(0, DocsFontFeed.feedScripts(listOf("Thai"), listed = { files }, read = read) { 1 }.files)
        val han = DocsFontFeed.feedScripts(listOf("Hani", "Thai"), listed = { files }, read = read) { 1 }
        assertEquals(1, han.files)
        assertEquals(1_000L, han.bytes)
        assertEquals(0, DocsFontFeed.feedScripts(listOf("Jpan"), listed = { files }, read = read) { 1 }.files)
    }
}
