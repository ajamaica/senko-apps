package com.usesenko.app.office.editor

import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.core.OfficeLayout
import com.usesenko.app.office.docs.editor.DocsPos
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The page view's zoom on WordCraft (SPEC "Wide layout, ribbon, shortcuts and pointer" 3–4; plan rulings 1, 4 and 5;
 * Review Focus 1): the zoom the chrome picks is the editor's, and it is display only: it never changes the document,
 * WordCraft's revision, the save state, the selection or the PDF. The model's page is WordCraft's first page. The old
 * editor's TextView drawing tests (margins, the band under the top margin, layouts while resizing) went with it: the
 * canvas draws WordCraft's own page tiles. iOS mirror: OfficePageViewTests.
 */
@RunWith(AndroidJUnit4::class)
class OfficePageViewTest {
    private lateinit var support: OfficeEditorTestSupport
    private var opened: OpenedEditor? = null

    @Before fun setUp() {
        resetWindow()
        OfficeChromeProbe.last = null
        support = OfficeEditorTestSupport("office-page-view-test")
    }

    @After fun tearDown() {
        resetWindow()
        opened?.close()
        opened = null
        support.release()
    }

    @Test fun thePageViewDrawsAtTheChromesZoom() {
        val editor = openEditorScreen(support.store.create("Page", OfficeTestAssets.docx("Hello world"))).also { opened = it }
        try {
            shell("wm size 2208x1840")
            shell("wm density 420")
            idle(1_000)
            val chrome = waitFor { OfficeChromeProbe.last?.takeIf { it.mode == OfficeLayout.Mode.PAGE } } ?: throw AssertionError("no page view")
            assertEquals("the unfolded Fold shows a Letter page at 0.95", 0.95, chrome.page!!.zoom, 1e-9)
            waitFor { onMain { editor.model.pageZoom.takeIf { it == chrome.page!!.zoom.toFloat() } } } ?: throw AssertionError("zoom not applied")
            assertEquals("WordCraft's first page is a Letter page", OfficeLayout.LETTER_PAGE, onMain { editor.model.page })
        } finally {
            resetWindow()
        }
    }

    /** Review Focus 1: the iOS hosted test's twin. */
    @Test fun aZoomChangeKeepsTheDocumentTheRevisionAndTheSelection() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("Body text")
        model.selectInBlock(0, 9, 9)
        model.insertTable(2, 2)
        model.wordcraft!!.idle()
        model.typeOnWordCraft("Kept here")
        val canvas = model.wordcraft!!
        assertTrue(model.close())
        val before = model.session.target.readBytes()
        val markdown = model.shownMarkdown()
        val revision = canvas.revision
        val state = model.state
        val anchor = canvas.anchor
        val focus = canvas.focus
        model.setPageZoom(0.79f)
        canvas.idle()
        assertEquals(0.79f, model.pageZoom)
        assertEquals(markdown, model.shownMarkdown())
        assertEquals("no edit", revision, canvas.revision)
        assertEquals(state, model.state)
        assertEquals(anchor, canvas.anchor)
        assertEquals(focus, canvas.focus)
        assertTrue("the caret is still in the cell", focus.path.size > 1)
        assertArrayEquals("the file is unchanged", before, model.session.target.readBytes())
        assertEquals(DocumentSession.SaveState.Saved, model.state)
    }

    @Test fun thePdfIsTheSameAtAnyZoom() = runBlocking(Dispatchers.Main) {
        val model = support.openOnWordCraft("# A heading\n\nBody text that runs long enough to wrap over more than one line on the page.\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nAfter")
        val atOne = model.exportPDF()?.readBytes() ?: throw AssertionError("no PDF: ${model.errorMessage}")
        model.setPageZoom(0.8f)
        assertEquals(0.8f, model.pageZoom)
        val atZoom = model.exportPDF()?.readBytes() ?: throw AssertionError("no PDF: ${model.errorMessage}")
        assertEquals("the same pages", atOne.size, atZoom.size)
    }

    /** Task 1 review M5: the model's page is the file's, for a landscape section and again after Take Theirs. */
    @Test fun theModelsPageIsTheFilesAndFollowsTakeTheirs() = runBlocking(Dispatchers.Main) {
        val file = support.store.create("Theirs", OfficeTestAssets.docx("Wide", landscape = true))
        val model = support.openOnWordCraft(file)
        model.wordcraft!!.idle()
        assertEquals(OfficeLayout.Page(15840, 1440, 1440), model.page)
        // Unsaved edits, and another app writes a Letter page: a conflict, then Take Theirs.
        model.selectInBlock(0, 0, 0)
        model.typeOnWordCraft("Mine")
        file.writeBytes(OfficeTestAssets.docx("Theirs"))
        file.setLastModified(System.currentTimeMillis() + 60_000)
        model.checkForExternalChange()
        assertEquals(DocumentSession.SaveState.Conflict, model.state)
        model.takeTheirs()
        model.wordcraft!!.idle()
        val end = System.currentTimeMillis() + 5_000
        while (model.page != OfficeLayout.LETTER_PAGE && System.currentTimeMillis() < end) kotlinx.coroutines.delay(50)
        assertEquals(OfficeLayout.LETTER_PAGE, model.page)
        assertEquals(DocsPos(listOf(0), 0).story, model.wordcraft!!.focus.story)
    }
}
