package com.usesenko.app.office.docs

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.core.DocumentSession
import com.usesenko.app.office.docs.core.DocsEngine
import com.usesenko.app.office.docs.editor.DocsCanvasSession
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.docs.editor.DocsPos
import com.usesenko.app.office.docs.editor.DocsEditorSetup
import com.usesenko.app.office.editor.OfficeEditorModel
import com.usesenko.app.office.editor.OfficeEditorTestSupport
import com.usesenko.app.office.editor.OfficeTestAssets
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The Docs editor with WordCraft attached (D2 build-out), at the model: saving through the session's external writer,
 * rename, conflicts, find and replace, the Table tab, the TalkBack paragraphs and Make Larger / Smaller. The model and
 * the canvas session live on the main thread, so each test runs there. iOS: DocsWordCraftEditorTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class DocsWordCraftEditorTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private lateinit var support: OfficeEditorTestSupport
    /** Every model a test opened: released after it, as the editor does, so their WordCraft sessions close. */
    private val opened = mutableListOf<OfficeEditorModel>()

    @Before
    fun setUp() {
        support = OfficeEditorTestSupport("docs-wordcraft-editor-test")
    }

    @After
    fun tearDown() = runBlocking(Dispatchers.Main) { opened.forEach { it.release() } }

    private suspend fun open(template: String = "blank"): Pair<OfficeEditorModel, DocsCanvasSession> {
        val model = support.open(template).also { opened += it }
        assertTrue("WordCraft opens it", DocsEditorSetup.attach(model))
        val canvas = model.wordcraft!!
        canvas.idle()
        assertNull(canvas.failure)
        return model to canvas
    }

    /** The plain text of a `.docx` file, read by WordCraft. */
    private suspend fun text(of: File): String {
        val engine = DocsEngine.open(of.name, of.readBytes())
        try {
            return engine.run("""{"id":"document.text","params":{}}""", 1).json().getJSONObject("result").getString("text")
        } finally {
            engine.close()
        }
    }

    @Test
    fun typingIsSavedByTheSessionOnDone() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Hello WordCraft")
        canvas.idle()
        assertEquals("WordCraft's .docx is waiting to be written", DocumentSession.SaveState.Dirty, model.session.state)
        assertTrue("autosave is scheduled", support.scheduler.pending.isNotEmpty())
        assertTrue(model.close())
        assertEquals("Hello WordCraft", text(model.session.target))
    }

    @Test
    fun autosaveWritesWhatWordCraftHasSoFar() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Autosaved")
        canvas.idle()
        support.scheduler.fire()
        assertEquals(DocumentSession.SaveState.Saved, model.session.state)
        assertEquals("Autosaved", text(model.session.target))
    }

    @Test
    fun renameKeepsSavingToTheNewName() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("x")
        canvas.idle()
        model.rename("Renamed")
        assertNull(model.errorMessage)
        canvas.insert("y")
        canvas.idle()
        assertTrue(model.close())
        assertEquals("Renamed.docx", model.session.target.name)
        assertEquals("xy", text(model.session.target))
    }

    @Test
    fun aConflictKeepsMineUntilTheirsIsTakenThenWordCraftShowsTheFile() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("mine")
        canvas.idle()
        val letter = OfficeTestAssets.file("templates/letter.docx")
        model.session.target.writeBytes(letter.readBytes())
        model.session.target.setLastModified(System.currentTimeMillis() + 60_000)
        model.checkForExternalChange()
        assertEquals(DocumentSession.SaveState.Conflict, model.session.state)
        assertFalse(model.close())
        model.takeTheirs()
        assertEquals(DocumentSession.SaveState.Saved, model.session.state)
        canvas.idle()
        val shown = canvas.text()
        assertEquals(text(letter), shown)
        assertFalse(shown.contains("mine"))
    }

    @Test
    fun findAndReplaceRunOnWordCraft() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("one two one")
        canvas.idle()
        model.findQuery = "one"
        model.findNext()
        canvas.idle()
        assertEquals(2, model.findTotal)
        assertEquals(0, model.findCurrent)
        assertFalse("the match is selected", canvas.isCollapsed)
        model.replaceCurrent("1")
        canvas.idle()
        assertEquals("1 two one", canvas.text())
        model.replaceAll("1")
        canvas.idle()
        assertEquals("1 two 1", canvas.text())
        assertTrue(canvas.canUndo)
    }

    @Test
    fun theTableTabFollowsWordCraftsCaretIntoATable() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        assertFalse(model.tableTabAvailable)
        model.insertTable(2, 2)
        canvas.idle()
        assertTrue("the caret is in the new table's first cell", model.tableTabAvailable)
        assertTrue(model.canRun(OfficeEditorModel.TableCommand.INSERT_ROW_BELOW))
        model.run(OfficeEditorModel.TableCommand.INSERT_ROW_BELOW)
        canvas.idle()
        val rows = canvas.queued { engine ->
            val blocks = engine.inspect().json().getJSONObject("document").getJSONArray("blocks")
            (0 until blocks.length()).map { blocks.getJSONObject(it) }.first { it.optString("type") == "table" }.optInt("rows")
        }
        assertEquals(3, rows)
        model.run(OfficeEditorModel.TableCommand.DELETE_TABLE)
        canvas.idle()
        assertFalse(model.tableTabAvailable)
    }

    @Test
    fun talkBackReadsParagraphsAndHeadings() = runBlocking(Dispatchers.Main) {
        val (_, canvas) = open()
        canvas.insert("Title\nBody text")
        canvas.idle()
        canvas.select(DocsPos(listOf(0), 0), DocsPos(listOf(0), 0))
        canvas.applyStyle("Heading1")
        canvas.wantsParagraphs = true
        canvas.idle()
        assertEquals(listOf("Title", "Body text"), canvas.paragraphs.map { it.text })
        assertEquals(listOf(1, null), canvas.paragraphs.map { it.heading })
        // Review I-7: a long paragraph is read line by line, its lines together are its text.
        canvas.select(DocsPos(listOf(1), 9), DocsPos(listOf(1), 9))
        canvas.insert("\n" + "Several words wrap across the lines here. ".repeat(10))
        canvas.idle()
        val long = canvas.paragraphs.last()
        assertTrue(long.lines.size > 2)
        assertEquals(long.text, long.lines.joinToString("") { it.text })
        assertEquals(0, long.lines.first().start)
        assertEquals(long.text.toByteArray().size, long.lines.last().end)
        assertEquals(1, canvas.paragraphs.first().lines.size)
    }

    @Test
    fun makeLargerAndSmallerStopAtTheirLimits() = runBlocking(Dispatchers.Main) {
        val (_, canvas) = open()
        val view = DocsCanvasView(context, canvas)
        assertTrue(view.scale(1.25f))
        assertEquals(1.25f, view.userScale, 0.001f)
        while (view.scale(1.25f)) Unit
        assertEquals("3x at most", 3f, view.userScale, 0.001f)
        while (view.scale(0.8f)) Unit
        assertEquals("0.5x at least", 0.5f, view.userScale, 0.001f)
    }

    @Test
    fun darkModeDrawsTheBlankPageDark() = runBlocking(Dispatchers.Main) {
        val (_, canvas) = open()
        suspend fun corner(): Int = canvas.queued { engine -> engine.raster(0, 0.0, 0.0, 20.0, 20.0, 1.0).pixels[0].toInt() and 0xFF }
        val light = corner()
        canvas.setDark(true)
        canvas.idle()
        val dark = corner()
        assertTrue("light $light", light > 200)
        assertTrue("dark $dark", dark < 80)
    }

    // Clipboard (review C-1)

    @Test
    fun copyCutAndPasteRunOnWordCraftsClipboard() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Alpha beta")
        canvas.idle()
        canvas.select(DocsPos(listOf(0), 0), DocsPos(listOf(0), 5))
        canvas.idle()
        assertEquals("Alpha", canvas.copySelection())
        canvas.select(DocsPos(listOf(0), 3), DocsPos(listOf(0), 3))
        canvas.idle()
        assertNull("a caret copies nothing", canvas.copySelection())

        canvas.select(DocsPos(listOf(0), 10), DocsPos(listOf(0), 10))
        canvas.paste(DocsCanvasSession.Clipboard(text = " gamma"))
        canvas.idle()
        assertEquals("Alpha beta gamma", canvas.text())

        canvas.select(DocsPos(listOf(0), 0), DocsPos(listOf(0), 6))
        canvas.idle()
        assertEquals("Alpha ", canvas.cutSelection())
        assertEquals("beta gamma", canvas.text())
        assertEquals("a cut is an edit the session saves", DocumentSession.SaveState.Dirty, model.session.state)

        // Rich text from another app keeps its formatting (WordCraft's HTML import).
        canvas.select(DocsPos(listOf(0), 10), DocsPos(listOf(0), 10))
        canvas.paste(DocsCanvasSession.Clipboard(html = "<p><b>Bold</b> words</p>", text = "Bold words"))
        canvas.idle()
        assertTrue(canvas.text(), canvas.text().contains("Bold words"))
        val inspected = canvas.queued { engine -> engine.inspect().text() }
        assertTrue("the pasted bold run is bold", inspected.contains("\"bold\":true"))
        assertTrue(canvas.canUndo)
    }

    @Test
    fun ctrlKeysAndTheImeMenuReachTheClipboard() = runBlocking(Dispatchers.Main) {
        val (_, canvas) = open()
        val view = DocsCanvasView(context, canvas)
        canvas.insert("Copy me")
        canvas.idle()
        canvas.select(DocsPos(listOf(0), 0), DocsPos(listOf(0), 4))
        canvas.idle()
        // Ctrl+C is the clipboard's (handled, not typed); reading another app's clipboard needs a focused window,
        // which the paste through the session above covers.
        val before = canvas.text()
        assertTrue(view.dispatchKeyEvent(android.view.KeyEvent(0, 0, android.view.KeyEvent.ACTION_DOWN, android.view.KeyEvent.KEYCODE_C, 0,
            android.view.KeyEvent.META_CTRL_ON or android.view.KeyEvent.META_CTRL_LEFT_ON)))
        canvas.idle()
        assertEquals("Ctrl+C types nothing", before, canvas.text())
        assertTrue(view.onCreateInputConnection(android.view.inputmethod.EditorInfo()).performContextMenuAction(android.R.id.selectAll))
        canvas.idle()
        assertFalse(canvas.isCollapsed)
    }

    // Share and Document Info (review C-2)

    @Test
    fun shareAndInfoReadWhatWordCraftShows() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Shared words here\nSecond paragraph")
        // No idle: the exports wait for WordCraft's queue themselves.
        val markdown = model.exportMarkdown()!!
        val md = markdown.readText()
        assertTrue(md, md.contains("Shared words here") && md.contains("Second paragraph"))
        assertEquals("md", markdown.extension)

        val pdf = model.exportPDF()!!
        assertEquals("%PDF", pdf.readBytes().copyOfRange(0, 4).toString(Charsets.US_ASCII))
        android.graphics.pdf.PdfRenderer(android.os.ParcelFileDescriptor.open(pdf, android.os.ParcelFileDescriptor.MODE_READ_ONLY)).use {
            assertEquals(1, it.pageCount)
        }

        canvas.insert(" more")
        val docx = model.exportDocx()!!
        assertEquals("the copy has the last keystrokes", "Shared words here\nSecond paragraph more", text(docx))

        val info = model.documentInfo()
        assertEquals(6, info.words)
        assertEquals(2, info.paragraphs)
        assertEquals("Shared words hereSecond paragraph more".length, info.characters)
    }

    // Opening, errors shown, queued edits saved on close (review I-1, I-3, I-5, I-6)

    private fun plainDocument(): File = File(support.store.root.apply { mkdirs() }, "Plain.docx").apply {
        writeBytes(OfficeTestAssets.file("fixtures/01-plain.docx").readBytes())
    }

    private fun wordcraftModel(file: File): OfficeEditorModel = support.open(file).also { opened += it }

    @Test
    fun aFileOpensInTheEditorAndSavesThroughWordCraft() = runBlocking(Dispatchers.Main) {
        val file = plainDocument()
        val model = wordcraftModel(file)
        assertTrue(DocsEditorSetup.attach(model))
        val canvas = model.wordcraft!!
        assertTrue(canvas.text(), canvas.text().contains("Hello, world."))
        canvas.insert("Edited ")
        canvas.idle()
        assertTrue(model.close())
        assertTrue(text(file).startsWith("Edited Hello, world."))
    }

    @Test
    fun aFileWordCraftRefusesIsNotOpenedForEditing() = runBlocking(Dispatchers.Main) {
        val file = File(support.store.root.apply { mkdirs() }, "Broken.docx").apply { writeText("not a document") }
        assertFalse(DocsEditorSetup.attach(wordcraftModel(file)))
    }

    @Test
    fun aFailedWordCraftSaveShowsAsAFailure() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Typed")
        canvas.idle()
        canvas.onSaveFailed?.invoke()
        assertTrue("never Saved", model.session.state is DocumentSession.SaveState.Failed)
    }

    @Test
    fun closingSavesTheQueuedEditsBeforeTheSessionGoes() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Last words")
        // No idle: the editor goes while WordCraft still has the edit queued.
        model.closeWordCraftWhenIdle()
        canvas.idle()
        kotlinx.coroutines.delay(500)
        assertFalse("the session closed", canvas.isOpen)
        assertEquals("Last words", text(model.session.target))
    }

    @Test
    fun aFailingCallDoesNotStopLaterSaves() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        val failed = runCatching { canvas.queued<Unit> { throw org.json.JSONException("a malformed answer") } }
        assertTrue(failed.exceptionOrNull() is org.json.JSONException)
        canvas.insert("Still saved")
        canvas.idle()
        assertEquals(DocumentSession.SaveState.Dirty, model.session.state)
        assertTrue(model.close())
        assertEquals("Still saved", text(model.session.target))
    }

    // Agent edits and typing (review I-2)

    @Test
    fun typingDuringAnAgentEditIsNeitherLostNorAConflict() = runBlocking(Dispatchers.Main) {
        val (model, canvas) = open()
        canvas.insert("Start")
        canvas.idle()
        assertTrue(model.close())
        val env = com.usesenko.app.office.core.DocsEnvironment(
            documentsDir = support.store.root,
            template = { OfficeTestAssets.file("templates/$it.docx").readBytes() },
            readInput = { if (it == "/in/a.md") "Appended by Senko" else null },
            resolveOutput = { null },
            openDocument = { if (it.name == model.session.target.name) model else null },
            showInEditor = { com.usesenko.app.office.core.DocsShowResult.SHOWN },
            openCore = { name, bytes -> com.usesenko.app.office.docs.core.DocsEngineCore.open(name, bytes) },
        )
        // The user types while the agent's append runs: each keystroke waits for the edit, none is refused.
        val appended = async { com.usesenko.app.office.core.DocsCommand.run(listOf("append", model.session.target.nameWithoutExtension, "--markdown=/in/a.md"), env) }
        for (word in listOf(" one", " two", " three")) {
            canvas.insert(word)
            yield()
        }
        val result = appended.await()
        assertEquals(result.message, 0, result.exit)
        canvas.idle()
        val shown = canvas.text()
        assertTrue(shown, shown.contains("one two three") && shown.contains("Appended by Senko"))
        assertNull("no call met the pending edit", canvas.failure)
        assertFalse(model.session.state == DocumentSession.SaveState.Conflict)
        assertTrue("the typing after the edit saves over the agent's file without a conflict", model.close())
        val saved = text(model.session.target)
        assertTrue(saved, saved.contains("one two three") && saved.contains("Appended by Senko"))
    }

    // The keyboard reads WordCraft's text (review I-8)

    @Test
    fun theKeyboardReadsTheTextAroundTheCaretAndSuggests() = runBlocking(Dispatchers.Main) {
        val (_, canvas) = open()
        val view = DocsCanvasView(context, canvas)
        canvas.insert("Hello world")
        canvas.idle()
        val info = android.view.inputmethod.EditorInfo()
        val connection = view.onCreateInputConnection(info)
        assertEquals("suggestions and autocorrect are on", 0, info.inputType and android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS)
        assertTrue(info.inputType and android.text.InputType.TYPE_TEXT_FLAG_AUTO_CORRECT != 0)
        assertEquals(11, info.initialSelStart)
        assertEquals("world", connection.getTextBeforeCursor(5, 0).toString())
        assertEquals("", connection.getTextAfterCursor(5, 0).toString())
        assertTrue(connection.setSelection(0, 5))
        canvas.idle()
        assertEquals("Hello", connection.getSelectedText(0).toString())
        assertEquals(" world", connection.getTextAfterCursor(10, 0).toString())
        val extracted = connection.getExtractedText(android.view.inputmethod.ExtractedTextRequest(), 0)
        assertEquals("Hello world", extracted.text.toString())
        assertEquals(0, extracted.selectionStart)
        assertEquals(5, extracted.selectionEnd)
    }

    // Pictures (review I-9)

    @Test
    fun aTapSelectsAPictureForAltTextReplaceAndDelete() = runBlocking(Dispatchers.Main) {
        val file = support.store.create("Picture", OfficeTestAssets.file("fixtures/08-image.docx").readBytes())
        val model = support.open(file).also { opened += it }
        assertTrue(DocsEditorSetup.attach(model))
        val canvas = model.wordcraft!!
        var tapped: Pair<Float, Float>? = null
        search@ for (y in 72..720 step 12) {
            for (x in 90..520 step 40) {
                canvas.tap(0, x.toFloat(), y.toFloat())
                canvas.idle()
                if (canvas.selectedPicture != null) {
                    tapped = x.toFloat() to y.toFloat()
                    break@search
                }
            }
        }
        tapped ?: throw AssertionError("a tap on the fixture's picture selects it")
        assertTrue("the picture actions show", model.selectedPicture)
        // The resize handle's drag ends in WordCraft's picture.size, proportions kept.
        val before = canvas.selectedPicture!!.frame
        canvas.resizeSelectedPicture(100f)
        canvas.idle()
        val after = canvas.selectedPicture?.frame ?: throw AssertionError("still selected after the resize")
        assertEquals(100f, after.w, 1f)
        assertEquals(before.h / before.w, after.h / after.w, 0.02f)
        val cx = after.x + after.w / 2
        val cy = after.y + after.h / 2

        model.setAltText("Hills at dawn")
        canvas.idle()
        canvas.tap(0, 560f, 760f)
        canvas.idle()
        assertNull("a tap elsewhere ends the picture selection", canvas.selectedPicture)
        assertFalse(model.selectedPicture)
        canvas.tap(0, cx, cy)
        canvas.idle()
        assertEquals("Hills at dawn", model.altText())

        model.deleteImage()
        canvas.idle()
        canvas.tap(0, cx, cy)
        canvas.idle()
        assertNull("Delete took the picture out", canvas.selectedPicture)
        assertTrue(canvas.canUndo)
    }
}
