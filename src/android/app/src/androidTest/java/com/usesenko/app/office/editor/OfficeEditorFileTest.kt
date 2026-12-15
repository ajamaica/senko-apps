package com.usesenko.app.office.editor

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.office.docs.core.DocsEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The editor's file actions on WordCraft (moved from the old editor's OfficeEditorFileTest and OfficeEditorImageTest):
 * the exports, Document Info, delete, a failed delete, an inserted picture. The model and WordCraft's session live on
 * the main thread, so each test runs there. iOS mirror: OfficeEditorFileTests.
 */
@RunWith(AndroidJUnit4::class)
class OfficeEditorFileTest {
    private lateinit var support: OfficeEditorTestSupport

    @Before fun setUp() {
        support = OfficeEditorTestSupport("office-editor-file-test")
    }

    @After fun tearDown() {
        support.store.root.setWritable(true)
        support.release()
    }

    private suspend fun saved(file: File): String = DocsEngine.open(file.name, file.readBytes()).use { it.markdown() }

    @Test fun theExportsAreReadableFiles() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("# Title\n\nSome words here.")
        model.selectInBlock(0, 0, 0)
        model.typeOnWordCraft("New ")

        val docx = model.exportDocx() ?: throw AssertionError("no .docx: ${model.errorMessage}")
        assertTrue(saved(docx), saved(docx).contains("New Title"))

        val markdown = model.exportMarkdown() ?: throw AssertionError("no .md: ${model.errorMessage}")
        assertEquals("md", markdown.extension)
        assertTrue(markdown.readText().contains("Some words here."))

        val pdf = model.exportPDF() ?: throw AssertionError("no .pdf: ${model.errorMessage}")
        assertEquals("pdf", pdf.extension)
        assertTrue(pdf.readBytes().take(4).toByteArray().contentEquals("%PDF".toByteArray()))
        // Exports go under the test's export root, each in its own folder.
        for (file in listOf(docx, markdown, pdf)) assertTrue(file.path, file.canonicalPath.startsWith(support.exportRoot.canonicalPath))
    }

    @Test fun documentInfoCountsWhatWordCraftShows() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("One two three.\n\nFour five.")
        assertTrue(model.close())
        val info = model.documentInfo()
        assertEquals(5, info.words)
        assertEquals(2, info.paragraphs)
        assertEquals("One two three.Four five.".length, info.characters)
        assertNotNull(info.modifiedMs)
        assertTrue((info.bytes ?: 0) > 0)
    }

    @Test fun deleteRemovesTheFileAndNothingIsSavedAfterwards() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("x")
        model.selectInBlock(0, 0, 0)
        model.typeOnWordCraft("y")
        assertTrue(model.deleteDocument())
        support.scheduler.fire()
        model.close()
        assertEquals(emptyList<String>(), support.store.list().map { it.title })
    }

    @Test fun aFailedDeleteKeepsUnsavedEdits() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("x")
        val file = model.session.target
        model.selectInBlock(0, 0, 0)
        model.typeOnWordCraft("y")
        Assume.assumeTrue(support.store.root.setWritable(false))
        try {
            Assume.assumeFalse("running as root", runCatching { File(support.store.root, "probe").createNewFile() }.getOrDefault(false))
            assertFalse(model.deleteDocument())
            assertNotNull(model.errorMessage)
        } finally {
            support.store.root.setWritable(true)
        }
        assertTrue(model.close())
        assertTrue(saved(file).contains("yx"))
    }

    /** A wide picture is fitted to the page's text width (6.5 in on Letter) at its own proportions, and is saved. */
    @Test fun anInsertedPictureIsFittedToThePageAndSaved() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("ab")
        model.selectInBlock(0, 1, 1)
        model.insertImage(OfficeTestAssets.png(1200, 600))
        assertNull(model.errorMessage)
        model.wordcraft!!.idle()
        assertTrue(model.close())

        val reopened = support.openOnWordCraft(model.session.target)
        assertTrue("the picture is there", reopened.wordcraft!!.selectPictureByTapping())
        val frame = reopened.wordcraft!!.selectedPicture!!.frame
        assertEquals(OfficeLooks.MAX_PICTURE_WIDTH.toFloat(), frame.w, 1f)
        assertEquals(OfficeLooks.MAX_PICTURE_WIDTH.toFloat() / 2, frame.h, 1f)
    }

    @Test fun anUnreadablePictureSaysSoAndChangesNothing() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("ab")
        val before = model.shownMarkdown()
        model.insertImage("not a picture".toByteArray())
        assertEquals(OfficeEditorModel.PICTURE_UNREADABLE, model.errorMessage)
        assertEquals(before, model.shownMarkdown())
    }
}
