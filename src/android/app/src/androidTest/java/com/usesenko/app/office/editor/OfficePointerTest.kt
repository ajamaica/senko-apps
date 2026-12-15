package com.usesenko.app.office.editor

import android.graphics.Rect
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.PointerIcon
import android.view.View
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.R
import com.usesenko.app.office.core.OfficeCommand
import com.usesenko.app.office.core.OfficeLayout
import com.usesenko.app.office.docs.editor.DocsCanvasView
import com.usesenko.app.office.docs.editor.DocsPos
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * The pointer on the WordCraft page in the page view (SPEC "Wide layout, ribbon, shortcuts and pointer" 4 and 8; plan
 * rulings 14 and 15), on the unfolded Fold: pointer icons, the hand over buttons, mouse drag selection, the wheel, and
 * right-click menus on a picture, the text and a table cell. iOS mirror: OfficePointerTests.swift.
 */
@RunWith(AndroidJUnit4::class)
class OfficePointerTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext
    private lateinit var support: OfficeEditorTestSupport
    private var opened: OpenedEditor? = null

    @Before fun setUp() {
        requireEnglishStrings()
        resetWindow()
        OfficeChromeProbe.last = null
        support = OfficeEditorTestSupport("office-pointer-test")
    }

    @After fun tearDown() {
        opened?.let { editor -> runCatching { onMain { editor.canvas.dismissEditMenu() } } }
        idle(300)
        opened?.close()
        opened = null
        resetWindow()
    }

    private fun document(markdown: String): File = support.store.create("Pointer", OfficeTestAssets.docx(markdown))

    private fun pictureDocument(): File = support.store.create("Picture", OfficeTestAssets.file("fixtures/08-image.docx").readBytes())

    /** The editor on [file] in the page view of the unfolded Fold (2208 × 1840 at 420: 841 dp wide, zoom 0.95). */
    private fun openPageView(file: File): OpenedEditor {
        shell("wm size 2208x1840")
        shell("wm density 420")
        val editor = openEditorScreen(file, hardwareKeyboard = "on").also { opened = it }
        idle(1_000)
        val chrome = waitFor { OfficeChromeProbe.last?.takeIf { it.mode == OfficeLayout.Mode.PAGE } } ?: throw AssertionError("no page view")
        waitFor { onMain { editor.model.pageZoom.takeIf { it == chrome.page!!.zoom.toFloat() } } } ?: throw AssertionError("zoom not applied")
        editor.settle()
        return editor
    }

    private fun mouse(action: Int, x: Float, y: Float, buttons: Int = 0, downTime: Long = SystemClock.uptimeMillis()): MotionEvent {
        val properties = arrayOf(MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE })
        val coords = arrayOf(MotionEvent.PointerCoords().apply { this.x = x; this.y = y; pressure = if (buttons != 0) 1f else 0f; size = 1f })
        return MotionEvent.obtain(downTime, SystemClock.uptimeMillis(), action, 1, properties, coords, 0, buttons, 1f, 1f, 0, 0,
            InputDevice.SOURCE_MOUSE, 0)
    }

    private fun scroll(x: Float, y: Float, vertical: Float, horizontal: Float = 0f): MotionEvent {
        val properties = arrayOf(MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_MOUSE })
        val coords = arrayOf(MotionEvent.PointerCoords().apply {
            this.x = x
            this.y = y
            setAxisValue(MotionEvent.AXIS_VSCROLL, vertical)
            setAxisValue(MotionEvent.AXIS_HSCROLL, horizontal)
        })
        val now = SystemClock.uptimeMillis()
        return MotionEvent.obtain(now, now, MotionEvent.ACTION_SCROLL, 1, properties, coords, 0, 0, 1f, 1f, 0, 0, InputDevice.SOURCE_MOUSE, 0)
    }

    private fun icon(type: Int): PointerIcon = PointerIcon.getSystemIcon(context, type)

    /** Where WordCraft draws the caret for [pos], in the canvas's coordinates (its line's middle). */
    private fun caretPoint(editor: OpenedEditor, pos: DocsPos): Pair<Float, Float> = runBlocking(Dispatchers.Main) {
        val session = editor.canvas.session
        session.select(pos, pos)
        session.idle()
        val caret = session.focusCaret ?: throw AssertionError("no caret at $pos")
        editor.canvas.viewPoint(caret.x, caret.top + caret.height / 2, caret.page)
    }

    /** Selects the picture of 08-image by tapping it, then returns its frame's middle and corner (canvas coordinates). */
    private fun pictureCenterAndCorner(editor: OpenedEditor): Pair<Pair<Float, Float>, Pair<Float, Float>> {
        check(runBlocking(Dispatchers.Main) { editor.canvas.session.selectPictureByTapping() }) { "no picture on page 0" }
        idle(300)
        return onMain {
            val picture = editor.canvas.session.selectedPicture!!
            val f = picture.frame
            editor.canvas.viewPoint(f.x + f.w / 2, f.y + f.h / 2, picture.page) to editor.canvas.viewPoint(f.right, f.bottom, picture.page)
        }
    }

    // The menu: the canvas's floating edit menu, read from the canvas (the floating toolbar puts its later items
    // behind More options, out of UiAutomation's reach).

    /** Waits until the edit menu shows, then returns its items' titles and whether each is enabled. */
    private fun menu(editor: OpenedEditor): Map<String, Boolean> {
        waitFor { onMain { editor.canvas.editMenuShown }.takeIf { it } } ?: throw AssertionError("no edit menu")
        return onMain { editor.canvas.editMenuItems().associate { it.title to it.enabled } }
    }

    private fun choose(editor: OpenedEditor, title: String) {
        val item = onMain { editor.canvas.editMenuItems().firstOrNull { it.title == title } } ?: throw AssertionError("the menu has no $title")
        assertTrue("$title runs", onMain { editor.canvas.runEditMenuItem(item.id) })
        editor.settle()
    }

    private fun closeMenu(editor: OpenedEditor) {
        onMain { editor.canvas.dismissEditMenu() }
        idle(300)
    }

    // Tests

    @Test fun pointerIconsFollowThePagesTheCanvasAndTheHandle() {
        val editor = openPageView(pictureDocument())
        val canvas = editor.canvas
        onMain {
            val (x, y) = canvas.viewPoint(100f, 80f, 0)
            assertEquals("text", DocsCanvasView.PointerTarget.TEXT, canvas.pointerTarget(x, y))
            assertEquals("an I-beam over the page", icon(PointerIcon.TYPE_TEXT), canvas.onResolvePointerIcon(mouse(MotionEvent.ACTION_HOVER_MOVE, x, y), 0))
            val (left, _) = canvas.viewPoint(0f, 80f, 0)
            assertTrue("the canvas shows left of the page", left > 12)
            assertEquals("canvas", DocsCanvasView.PointerTarget.CANVAS, canvas.pointerTarget(left / 2, y))
            assertEquals("the arrow over the canvas", icon(PointerIcon.TYPE_ARROW),
                canvas.onResolvePointerIcon(mouse(MotionEvent.ACTION_HOVER_MOVE, left / 2, y), 0))
        }
        val (center, corner) = pictureCenterAndCorner(editor)
        onMain {
            assertEquals("handle", DocsCanvasView.PointerTarget.PICTURE_HANDLE, canvas.pointerTarget(corner.first, corner.second))
            assertEquals("the diagonal resize pointer over the handle", icon(PointerIcon.TYPE_TOP_LEFT_DIAGONAL_DOUBLE_ARROW),
                canvas.onResolvePointerIcon(mouse(MotionEvent.ACTION_HOVER_MOVE, corner.first, corner.second), 0))
            assertEquals("picture", DocsCanvasView.PointerTarget.PICTURE, canvas.pointerTarget(center.first, center.second))
        }
    }

    @Test fun buttonsShowAHandOnHover() {
        val editor = openPageView(document("Text"))
        val bold = waitFor { node("office.format.bold") } ?: throw AssertionError("no ribbon Bold")
        val bounds = Rect().also(bold::getBoundsInScreen)
        onMain {
            val compose = generateSequence(listOf<View>(editor.activity.window.decorView)) { level ->
                level.flatMap { (it as? android.view.ViewGroup)?.let { group -> (0 until group.childCount).map(group::getChildAt) } ?: emptyList() }
                    .ifEmpty { null }
            }.flatten().first { it.javaClass.name.endsWith("AndroidComposeView") }
            val origin = IntArray(2).also(compose::getLocationOnScreen)
            val x = bounds.exactCenterX() - origin[0]
            val y = bounds.exactCenterY() - origin[1]
            val enter = mouse(MotionEvent.ACTION_HOVER_ENTER, x, y)
            val move = mouse(MotionEvent.ACTION_HOVER_MOVE, x, y)
            compose.dispatchGenericMotionEvent(enter)
            compose.dispatchGenericMotionEvent(move)
            assertEquals("a hand over the ribbon's Bold", icon(PointerIcon.TYPE_HAND), compose.onResolvePointerIcon(move, 0))
        }
    }

    @Test fun aMouseDragSelectsText() {
        val editor = openPageView(document("Para one\n\nPara two"))
        val (x0, y0) = caretPoint(editor, DocsPos(listOf(0), 0))
        // To the right end of the first line: past "Para one".
        val (x1, y1) = onMain {
            val caret = editor.canvas.session.focusCaret!!
            editor.canvas.viewPoint(editor.canvas.session.column.second - 2f, caret.top + caret.height / 2, caret.page)
        }
        runBlocking(Dispatchers.Main) {
            editor.canvas.session.select(DocsPos(listOf(1), 0), DocsPos(listOf(1), 0))
            editor.canvas.session.idle()
        }
        onMain {
            val canvas = editor.canvas
            val down = SystemClock.uptimeMillis()
            canvas.dispatchTouchEvent(mouse(MotionEvent.ACTION_DOWN, x0 + 1, y0, MotionEvent.BUTTON_PRIMARY, down))
            for (step in 1..5) {
                canvas.dispatchTouchEvent(mouse(MotionEvent.ACTION_MOVE, x0 + (x1 - x0) * step / 5, y0 + (y1 - y0) * step / 5, MotionEvent.BUTTON_PRIMARY, down))
            }
            canvas.dispatchTouchEvent(mouse(MotionEvent.ACTION_UP, x1, y1, 0, down))
        }
        editor.settle()
        val (anchor, focus) = onMain { editor.canvas.session.anchor to editor.canvas.session.focus }
        assertEquals("the drag selects \"Para one\"", DocsPos(listOf(0), 0) to DocsPos(listOf(0), 8), anchor to focus)
    }

    @Test fun theWheelScrollsThePageAnywhere() {
        val editor = openPageView(document((0 until 300).joinToString("\n\n") { "Line $it of the document" }))
        val canvas = editor.canvas
        val (textX, textY) = onMain { canvas.viewPoint(100f, 200f, 0) }
        val (left, _) = onMain { canvas.viewPoint(0f, 200f, 0) }
        val before = onMain { canvas.scrollY }
        onMain { canvas.dispatchGenericMotionEvent(scroll(left / 2, textY, -5f)) }
        idle(200)
        val afterCanvas = onMain { canvas.scrollY }
        assertTrue("the wheel over the canvas scrolls ($before → $afterCanvas)", afterCanvas > before)
        onMain { canvas.dispatchGenericMotionEvent(scroll(textX, textY, -5f)) }
        idle(200)
        val afterText = onMain { canvas.scrollY }
        assertTrue("the wheel over the text scrolls ($afterCanvas → $afterText)", afterText > afterCanvas)
        val sideways = onMain { canvas.scrollX }
        onMain { canvas.dispatchGenericMotionEvent(scroll(textX, textY, 0f, horizontal = 5f)) }
        idle(200)
        assertEquals("nothing scrolls sideways", sideways, onMain { canvas.scrollX })
        assertEquals("a sideways wheel doesn't scroll up or down", afterText, onMain { canvas.scrollY })
    }

    @Test fun secondaryClickOnAPictureOffersItsActions() {
        val editor = openPageView(pictureDocument())
        val (center, _) = pictureCenterAndCorner(editor)
        // Where it is on its page, to look for it after Delete (08-image has another picture).
        val (page, middle) = onMain {
            val picture = editor.canvas.session.selectedPicture!!
            picture.page to (picture.frame.x + picture.frame.w / 2 to picture.frame.y + picture.frame.h / 2)
        }
        // Put it down, then right-click it: the click selects it first.
        runBlocking(Dispatchers.Main) { editor.canvas.session.tap(0, 560f, 760f); editor.canvas.session.idle() }
        assertFalse(onMain { editor.model.selectedPicture })
        assertTrue("the context click is handled", onMain { editor.canvas.performContextClick(center.first, center.second) })
        editor.settle()
        idle(500)
        assertTrue("the picture is selected first", onMain { editor.model.selectedPicture })
        val items = menu(editor)
        for (title in listOf(R.string.office_picture_alt_text, R.string.office_picture_replace, R.string.office_picture_delete)) {
            assertEquals(context.getString(title), true, items[context.getString(title)])
        }
        // Delete from the menu is the Delete button's: the picture is gone, as one undo step.
        choose(editor, context.getString(R.string.office_picture_delete))
        editor.settle()
        assertTrue("one undo step", onMain { editor.model.canUndo })
        runBlocking(Dispatchers.Main) { editor.canvas.session.tap(page, middle.first, middle.second); editor.canvas.session.idle() }
        assertFalse("the picture is gone: a tap where it was selects none", onMain { editor.canvas.session.selectedPicture != null })
    }

    /** Final review 7: the right-click Undo and Redo follow the document's history (the top bar's). */
    @Test fun secondaryClickUndoAndRedoFollowTheDocumentHistory() {
        val editor = openPageView(document("Para one\n\nPara two"))
        val (x, y) = caretPoint(editor, DocsPos(listOf(0), 2))
        fun expectHistory(label: String, undo: Boolean, redo: Boolean) {
            assertTrue(onMain { editor.canvas.performContextClick(x, y) })
            editor.settle()
            val items = menu(editor)
            assertTrue("$label: the platform's items", context.getString(android.R.string.selectAll) in items)
            assertEquals("$label: Undo", undo, context.getString(R.string.office_undo) in items)
            assertEquals("$label: Redo", redo, context.getString(R.string.office_redo) in items)
            closeMenu(editor)
        }
        runBlocking(Dispatchers.Main) {
            editor.canvas.session.select(DocsPos(listOf(0), 0), DocsPos(listOf(0), 8))
            editor.canvas.session.idle()
            editor.model.perform(OfficeCommand.BOLD)
            editor.canvas.session.idle()
        }
        assertTrue(onMain { editor.model.canUndo })
        expectHistory("after Bold", undo = true, redo = false)
        runBlocking(Dispatchers.Main) { editor.model.perform(OfficeCommand.UNDO); editor.canvas.session.idle() }
        expectHistory("after its Undo", undo = false, redo = true)
    }

    @Test fun secondaryClickInACellOffersTheTableCommands() {
        val editor = openPageView(document("Before\n\n| A1 | B1 |\n|---|---|\n| A2 | B2 |\n\nAfter"))
        val (x, y) = caretPoint(editor, DocsPos(listOf(1, 1, 0, 0), 1))
        runBlocking(Dispatchers.Main) { editor.canvas.session.placeCaret(0); editor.canvas.session.idle() }
        assertFalse(onMain { editor.model.inTable })
        assertTrue("the context click is handled", onMain { editor.canvas.performContextClick(x, y) })
        editor.settle()
        idle(500)
        assertTrue("the caret goes into the cell first", onMain { editor.model.inTable })
        val items = menu(editor)
        for (entry in TABLE_COMMANDS) {
            assertEquals(context.getString(entry.label), onMain { editor.model.canRun(entry.command) }, items[context.getString(entry.label)])
        }
        choose(editor, context.getString(R.string.office_table_insert_row_below))
        editor.settle()
        val markdown = runBlocking(Dispatchers.Main) { editor.model.shownMarkdown() }
        assertEquals("a row was added: $markdown", 3, markdown.lines().count { it.trimStart().startsWith("|") && !it.contains("---") })
    }
}
