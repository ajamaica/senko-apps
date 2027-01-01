package com.usesenko.app.office.editor

import android.app.Activity
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.docs.editor.DocsPos
import com.usesenko.app.office.OfficeEnvironment
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.core.DocumentStore
import com.usesenko.app.office.core.OfficeLayout
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.ui.OfficeDocumentsScreen
import com.usesenko.app.ui.theme.SenkoTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import kotlin.math.abs

/**
 * The editor's wide and compact layouts on a resized emulator (plan Task 3,
 * rulings 7–9; Review Focus 1). `wm size` and `wm density` stand in for the
 * Galaxy Fold: 2208 × 1840 at 420 is the unfolded inner screen (about
 * 841 × 701 dp), 1248 × 1972 at 420 the cover screen (about 475 × 751 dp).
 * The window is always put back, in @After and in each test's finally.
 * The layout the screen chose is read from [OfficeChromeProbe], not guessed
 * from pixels. iOS mirror: the layout cases of OfficeEditorUITests.
 */
@RunWith(AndroidJUnit4::class)
class OfficeEditorLayoutTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private lateinit var store: DocumentStore
    private var opened: OpenedEditor? = null
    /** Files a test put in the app's real Documents folder, removed afterwards. */
    private val realDocuments = mutableListOf<File>()

    @Before fun setUp() {
        resetWindow()
        showDocsTab()
        OfficeChromeProbe.last = null
        // The editor saves through the app's own store, which takes only files in its folder.
        store = OfficeEnvironment.store(instrumentation.targetContext)
    }

    @After fun tearDown() {
        resetWindow()
        opened?.close()
        opened = null
        realDocuments.forEach { runCatching { store.delete(it) } }
        realDocuments.clear()
    }

    // Helpers

    private fun <T> main(block: () -> T): T {
        var result: Result<T>? = null
        instrumentation.runOnMainSync { result = runCatching(block) }
        return result!!.getOrThrow()
    }

    /** Runs [block] with the window as [size] at [density], putting it back however the block ends. */
    private fun resized(size: String, density: Int, block: () -> Unit) {
        try {
            resize(size, density)
            block()
        } finally {
            resetWindow()
        }
    }

    private fun resize(size: String, density: Int) {
        // The density first: a wide size at the device's own density can be the page view for a moment.
        shell("wm density $density")
        shell("wm size $size")
        idle(1_000)
    }

    private fun activity(): Activity = opened!!.activity

    /** Opens the editor screen on [file] and waits until WordCraft shows it. */
    private fun openEditor(file: File, landscape: Boolean = false): OpenedEditor {
        opened?.close()
        // Phase 6: on a landscape Letter page the unfolded Fold (841 dp) is under the page view's 0.75 zoom, so it keeps
        // the phone layout and its side panel (plan ruling 19).
        return openEditorScreen(file, landscapeSection = landscape).also { opened = it }
    }

    private fun blank(): File = store.create("Layout", OfficeTestAssets.file("templates/blank.docx").readBytes()).also { realDocuments += it }

    /** The body as WordCraft's Markdown, after its queued edits. */
    private fun shown(editor: OpenedEditor): String = runBlocking(Dispatchers.Main) { editor.model.shownMarkdown() }

    /** Inserts a 2 × 2 table at the caret (WordCraft puts the caret in its first cell) and types [text] there. */
    private fun insertTableAndType(editor: OpenedEditor, text: String) {
        runBlocking(Dispatchers.Main) {
            editor.model.insertTable(2, 2)
            editor.canvas.session.idle()
            editor.model.typeOnWordCraft(text)
        }
        idle(300)
    }

    // Tests

    @Test fun wideWindowMovesTheOpenSheetToTheSide() {
        openEditor(blank(), landscape = true)
        openTools("format")
        assertNotNull("the sheet opens on a phone", waitFor { node("office.panel.grabber") })
        // The open group goes with it (review Minor 3).
        openTools("insert")
        assertNotNull(waitFor { node("office.insert.pagebreak") })
        resized("2208x1840", 420) {
            waitFor { true.takeIf { node("office.panel.grabber") == null } } ?: throw AssertionError("still a sheet")
            val panel = waitFor { node("office.panel") } ?: throw AssertionError("the panel takes the sheet's place")
            assertNotNull("the panel opens on the same group", waitFor { node("office.insert.pagebreak") })
            assertNull(node("office.format.bold"))
            val chrome = OfficeChromeProbe.last!!
            // The canvas spans the editor's column beside the panel; the pages fit to the page column in it.
            val canvas = opened!!.canvas
            assertEquals(main { canvas.width / canvas.resources.displayMetrics.density }.toDouble(), widthDp(node("office.editor.page")!!), 2.0)
            assertEquals(minOf(chrome.pageColumnWidth, 671.8), main { canvas.fitWidth / canvas.resources.displayMetrics.density }.toDouble(), 2.0)
            assertEquals(321.0, widthDp(panel), 2.0)
            // Folding again gives the sheet back, still open.
            resetWindow()
            assertNotNull("back to the sheet", waitFor { node("office.panel.grabber") })
            assertNotNull("still on Insert", waitFor { node("office.insert.pagebreak") })
            // Back closes it, and the dock opens its own group.
            instrumentation.uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
            assertNotNull(waitFor { if (node("office.panel") == null) true else null })
            openTools("format")
            assertNotNull("Format again", waitFor { node("office.format.bold") })
        }
    }

    /**
     * As iOS: Insert › Table in the side panel inserts the table and leaves the panel open.
     */
    @Test fun insertTableKeepsTheSidePanelOpen() {
        val editor = openEditor(blank(), landscape = true)
        resized("2208x1840", 420) {
            openTools("insert")
            click("office.insert.table")
            click("office.insert.table.insert")
            waitFor { if (main { editor.model.tableTabAvailable }) true else null } ?: throw AssertionError("no table")
            idle(500)
            assertNotNull("the panel stays open", node("office.panel"))
        }
    }

    /** Unfolding with the caret in a table cell keeps the caret there and the cell's text, and it is saved. */
    @Test fun unfoldingWithTheCaretInACellKeepsTheCellAndItsText() {
        val editor = openEditor(blank(), landscape = true)
        insertTableAndType(editor, "Kept")
        val caret = main { editor.canvas.session.focus }
        assertTrue("the caret is in the table", caret.path.size > 1)
        resized("2208x1840", 420) {
            assertEquals(OfficeLayout.Mode.PHONE, OfficeChromeProbe.last!!.mode)
            assertEquals(caret, main { editor.canvas.session.focus })
            assertTrue(shown(editor).contains("Kept"))
        }
        // Folded back: still there, and saved.
        idle()
        assertEquals(caret, main { editor.canvas.session.focus })
        val target = main { editor.model.session.target }
        assertTrue(main { editor.model.close() })
        assertTrue(runBlocking { DocsEngine.open(target.name, target.readBytes()).use { it.markdown() } }.contains("Kept"))
    }

    @Test fun theDocumentsListIsCenteredOnAWideWindow() {
        // The list needs a document to show; it goes in the real folder and is removed afterwards.
        realDocuments += OfficeEnvironment.store(instrumentation.targetContext)
            .create("Layout test", OfficeTestAssets.file("templates/blank.docx").readBytes())
        openEditor(blank())
        resized("2208x1840", 420) {
            main { (activity() as ComponentActivity).setContent { SenkoTheme(darkTheme = false) { OfficeDocumentsScreen {} } } }
            val list = waitFor { node("office.documents.list") } ?: throw AssertionError("no list")
            val screen = boundsDp(node("office.documents")!!)
            val bounds = boundsDp(list)
            assertEquals(OfficeLayout.LIST_MAX_WIDTH, bounds.width().toDouble(), 2.0)
            assertTrue("centered: $bounds in $screen", abs(bounds.centerX() - screen.centerX()) <= 2f)
        }
    }

    // Phase 6: the page view and the ribbon (SPEC "Wide layout, ribbon, shortcuts and pointer" 1, 3–5).

    /** The window's chrome once the screen has laid it out at the current size. */
    private fun chromeAt(mode: OfficeLayout.Mode): OfficeLayout.Chrome =
        waitFor { OfficeChromeProbe.last?.takeIf { it.mode == mode } } ?: throw AssertionError("not $mode: ${OfficeChromeProbe.last}")

    @Test fun theUnfoldedFoldShowsThePageViewAndTheRibbon() {
        openEditor(blank())
        resized("2208x1840", 420) {
            val chrome = chromeAt(OfficeLayout.Mode.PAGE)
            assertEquals(0.95, chrome.page!!.zoom, 1e-9)
            assertNotNull("the ribbon", waitFor { node("office.ribbon") })
            assertNull("no dock in the page view", node("office.dock.format"))
            assertNotNull("Redo in the top bar", node("office.redo"))
            assertNotNull("Ask Senko in the ribbon", node("office.ask"))
        }
    }

    @Test fun uprightFoldIsThePageViewAt079() {
        openEditor(blank())
        resized("1840x2208", 420) {
            assertEquals(0.79, chromeAt(OfficeLayout.Mode.PAGE).page!!.zoom, 1e-9)
            assertNotNull(waitFor { node("office.ribbon") })
        }
    }

    @Test fun aLargeTabletShowsThePageAtOneToOne() {
        val editor = openEditor(blank())
        resized("2560x1600", 320) {
            val chrome = chromeAt(OfficeLayout.Mode.PAGE)
            assertEquals(1.0, chrome.page!!.zoom, 1e-9)
            waitFor { main { editor.model.pageZoom.takeIf { it == 1f } } } ?: throw AssertionError("the page wasn't applied")
        }
    }

    @Test fun a600dpPortraitTabletKeepsThePhoneLayout() {
        openEditor(blank())
        resized("1600x2560", 420) {
            // 609 × 975 dp: wide, but a Letter page would be under 0.75.
            idle()
            assertEquals(OfficeLayout.Mode.PHONE, chromeAt(OfficeLayout.Mode.PHONE).mode)
            assertNull(node("office.ribbon"))
            assertNotNull(node("office.toolBar"))
        }
    }

    @Test fun aPhoneInLandscapeKeepsThePhoneLayout() {
        openEditor(blank())
        resized("2400x1080", 420) {
            // 914 × 411 dp: not tall enough to be wide.
            idle()
            assertEquals(OfficeLayout.Mode.PHONE, chromeAt(OfficeLayout.Mode.PHONE).mode)
            assertNull(node("office.ribbon"))
        }
    }

    @Test fun theRibbonHasTheKeyboardRowsToolsInThePageView() {
        val editor = openEditor(blank())
        main { editor.canvas.focusAndShowKeyboard() }
        assertNotNull("the phone layout's row", waitFor { node("office.editor.keyboardButtons") })
        resized("2208x1840", 420) {
            chromeAt(OfficeLayout.Mode.PAGE)
            main { editor.canvas.focusAndShowKeyboard() }
            waitFor { true.takeIf { node("office.editor.keyboardButtons") == null } } ?: throw AssertionError("the row stayed with the ribbon")
            assertNotNull(node("office.ribbon"))
        }
    }

    /** The keyboard takes the page's foot: a caret that was there stays in view. */
    @Test fun theCaretStaysInViewWhenThePageGetsShorter() {
        val editor = openEditor(store.create("Long", OfficeTestAssets.docx((1..40).joinToString("\n\n") { "Line $it" })).also { realDocuments += it })
        fun caretY(): Float = main {
            val caret = editor.canvas.session.focusCaret!!
            editor.canvas.viewPoint(caret.x, caret.top + caret.height / 2, caret.page).second
        }
        val height = main { editor.canvas.height }
        val low = (39 downTo 0).first { line ->
            val at = DocsPos(listOf(line), 0)
            kotlinx.coroutines.runBlocking(kotlinx.coroutines.Dispatchers.Main) { editor.canvas.session.select(at, at); editor.canvas.session.idle() }
            caretY() in 0f..height * 0.9f
        }
        assertTrue("line $low is in the page's lower half", caretY() > height / 2)
        main { editor.canvas.focusAndShowKeyboard() }
        waitFor { true.takeIf { main { editor.canvas.height } < height } } ?: throw AssertionError("the keyboard took no room")
        idle(600)
        assertTrue("the caret at ${caretY()} of ${main { editor.canvas.height }}", caretY() in 0f..main { editor.canvas.height }.toFloat())
    }

    /** Review Focus 1, Android: a cell with typed text, Format open, crossing from the phone layout into the page view. */
    @Test fun crossingThePageThresholdKeepsTheCellTextAndUndo() {
        val editor = openEditor(blank(), landscape = true)
        try {
            resize("2208x1840", 420)   // 841 dp: (841 − 48) / 1069.2 = 0.74 → phone
            assertEquals(OfficeLayout.Mode.PHONE, chromeAt(OfficeLayout.Mode.PHONE).mode)
            assertEquals("the seed's page", 15840L, main { editor.model.page.width })
            insertTableAndType(editor, "Kept")
            openTools("styles")
            // Saved first, so a restyle that dirtied the session would show.
            waitFor(10_000) { main { editor.model.state.takeIf { it == DocumentSession.SaveState.Saved } } }
                ?: throw AssertionError("never saved")
            val undo = main { editor.canvas.session.revision }
            val state = main { editor.model.state }
            val caret = main { editor.canvas.session.focus }
            // Review I3: into a zoom other than 1, so the crossing really restyles. 981 × 818 dp: (981 − 48) / 1069.2 = 0.87.
            resize("2208x1840", 360)
            val chrome = chromeAt(OfficeLayout.Mode.PAGE)
            assertEquals(0.87, chrome.page!!.zoom, 1e-9)
            assertNotNull("the ribbon", waitFor { node("office.ribbon") })
            assertNull("no panel", node("office.panel"))
            assertTrue("the ribbon shows the tab Format showed", node("office.ribbon.tab.styles")!!.isSelected)
            waitFor { main { editor.model.pageZoom.takeIf { it == 0.87f } } } ?: throw AssertionError("zoom not applied")
            main {
                assertEquals("the caret stays in the cell", caret, editor.canvas.session.focus)
                assertEquals(undo, editor.canvas.session.revision)
                assertEquals("the restyle saves and dirties nothing", state, editor.model.state)
            }
            assertTrue(shown(editor).contains("Kept"))
        } finally {
            resetWindow()
        }
    }

    /**
     * Review Focus 1 / review I3: the same crossing with the cell's typing not yet saved. The zoom is applied
     * while the session is still Edited (the autosave waits 1.5 s after the last edit), and the restyle neither
     * saves nor adds an edit or an undo step; the typing reaches the file afterwards.
     */
    @Test fun crossingWithUnsavedTypingKeepsTheTypingTheCellAndTheUndoHistory() {
        val editor = openEditor(blank(), landscape = true)
        try {
            resize("2208x1840", 420)   // 841 dp: the phone layout for this page
            chromeAt(OfficeLayout.Mode.PHONE)
            insertTableAndType(editor, "Kept")
            // Saved, then one more edit: the crossing starts with exactly that edit unsaved.
            waitFor(10_000) { main { editor.model.state.takeIf { it == DocumentSession.SaveState.Saved } } }
                ?: throw AssertionError("never saved")
            runBlocking(Dispatchers.Main) { editor.model.typeOnWordCraft(" here") }
            val undo = main { editor.canvas.session.revision }
            val caret = main { editor.canvas.session.focus }
            assertEquals(DocumentSession.SaveState.Dirty, main { editor.model.state })
            shell("wm density 360")   // one window change: 981 × 818 dp, the page view at 0.87
            // The state the moment the zoom lands, read in the same main-thread turn as the zoom itself.
            var atZoom: DocumentSession.SaveState? = null
            waitFor(5_000) {
                main { editor.model.takeIf { it.pageZoom == 0.87f }?.also { atZoom = it.state } }
            } ?: throw AssertionError("zoom not applied (chrome ${OfficeChromeProbe.last})")
            assertEquals("still Edited when the restyle ran", DocumentSession.SaveState.Dirty, atZoom)
            main {
                assertEquals("no edit (WordCraft's revision)", undo, editor.canvas.session.revision)
                assertEquals(caret, editor.canvas.session.focus)
            }
            assertTrue(shown(editor).contains("Kept here"))
            assertNull("no panel", node("office.panel"))
            assertNotNull("the ribbon", waitFor { node("office.ribbon") })
            val target = main { editor.model.session.target }
            assertTrue(main { editor.model.close() })
            assertTrue(runBlocking { DocsEngine.open(target.name, target.readBytes()).use { it.markdown() } }.contains("Kept here"))
        } finally {
            resetWindow()
        }
    }
}
